#!/usr/bin/env python3
"""Check the app's own analyzer against LUDB lead I using only the Python standard library."""
import argparse
import collections
import json
import pathlib
import re
import statistics
import struct
import subprocess
import zipfile

parser = argparse.ArgumentParser()
parser.add_argument("zipfile", type=pathlib.Path)
parser.add_argument("executable", type=pathlib.Path)
parser.add_argument("--split", choices=["development", "holdout"], required=True)
args = parser.parse_args()

def reference_beats(data, rate):
    waves = []
    time = 0
    start = peak = kind = None
    words = iter(word for word, in struct.iter_unpack("<H", data))
    for word in words:
        code, difference = word >> 10, word & 1023
        if code == 59:  # WFDB SKIP stores the signed high word first.
            high, low = next(words), next(words)
            time += ((high if high < 32768 else high - 65536) << 16) + low
            continue
        if code == 0:
            break
        if code not in (1, 24, 27, 39, 40):
            raise ValueError(f"Unexpected LUDB annotation code {code}")
        time += difference
        if code == 39:
            start, peak, kind = time / rate, None, None
        elif code == 40:
            if kind is not None and start is not None:
                waves.append((kind, start, peak, time / rate))
            start = peak = kind = None
        else:
            peak, kind = time / rate, code
    beats = []
    for i, (kind, start, peak, end) in enumerate(waves):
        if kind != 1:
            continue
        points = dict(qrsOnset=start, rPeak=peak, qrsEnd=end)
        if i and waves[i-1][0] == 24:
            _, points["pOnset"], points["pPeak"], _ = waves[i-1]
        if i+1 < len(waves) and waves[i+1][0] == 27:
            _, _, points["tPeak"], points["tEnd"] = waves[i+1]
        beats.append(points)
    return beats

excerpts, references, diagnoses, rhythms = [], {}, {}, {}
with zipfile.ZipFile(args.zipfile) as archive:
    headers = sorted(f for f in archive.namelist() if f.endswith(".hea"))
    for header in headers:
        number = int(pathlib.PurePosixPath(header).stem)
        if number % 2 != (1 if args.split == "development" else 0):
            continue
        lines = archive.read(header).decode().splitlines()
        _, count, rate, length = lines[0].split()[:4]
        count, rate, length = int(count), int(rate), int(length)
        lead_index = next(i for i, line in enumerate(lines[1:1+count]) if line.split()[-1].lower() == "i")
        signal_file, fmt, units, *_ = lines[lead_index+1].split()
        assert fmt == "16"
        gain, baseline = map(float, re.fullmatch(r"([\d.]+)\((-?\d+)\)/mV", units).groups())
        directory = pathlib.PurePosixPath(header).parent
        words = struct.unpack("<" + str(count * length) + "h", archive.read(str(directory / signal_file)))
        samples = [(value - baseline) / gain for value in words[lead_index::count]]
        excerpts.append(dict(id=number, rate=rate, samples=samples))
        references[number] = reference_beats(archive.read(str(directory / f"{number}.i")), rate)
        rhythm_line = next((l for l in lines if l.lower().startswith("#rhythm:")), "")
        if rhythm_line:
            rhythms[number] = bool(re.search(r"\bsinus\b", rhythm_line, re.I))
        diagnoses[number] = any(re.search(r"\bventricular extrasystol", l, re.I) for l in lines)

process = subprocess.run([str(args.executable.resolve()), "--evaluate-jsonl"],
                         input="".join(json.dumps(s) + "\n" for s in excerpts), text=True,
                         stdout=subprocess.PIPE, check=True)
errors = collections.defaultdict(list)
total = collections.Counter()
r_detected = r_reference = r_matched = 0
pvc = collections.Counter()
sinus = collections.Counter()
for line in process.stdout.splitlines():
    result = json.loads(line)
    ref = references[result["id"]]
    if not ref:
        continue
    detected = [b for b in result["beats"] if b["readableR"]]
    predicted_pvc = result["pvc"] > 0
    pvc[diagnoses[result["id"]], predicted_pvc] += 1
    if result["id"] in rhythms:
        sinus[rhythms[result["id"]], result["rhythm"].startswith("窦性")] += 1
    r_reference += len(ref)
    near = [b for b in detected if ref[0]["rPeak"]-.10 <= b["points"]["rPeak"] <= ref[-1]["rPeak"]+.10]
    r_detected += len(near)
    pairs = sorted((abs(b["points"]["rPeak"]-r["rPeak"]), i, j) for i, r in enumerate(ref)
                   for j, b in enumerate(near) if abs(b["points"]["rPeak"]-r["rPeak"]) <= .10)
    matches, used = {}, set()
    for _, i, j in pairs:
        if i not in matches and j not in used:
            matches[i] = near[j]
            used.add(j)
    r_matched += len(matches)
    for i, expected in enumerate(ref):
        predicted = matches.get(i, {}).get("points", {})
        for key, value in expected.items():
            total[key] += 1
            if key in predicted:
                errors[key].append((predicted[key]-value)*1000)
        for metric, a, b in [("PR","pOnset","qrsOnset"), ("QRS","qrsOnset","qrsEnd"), ("QT","qrsOnset","tEnd")]:
            if a in expected and b in expected:
                total[metric] += 1
                if a in predicted and b in predicted:
                    errors[metric].append(((predicted[b]-predicted[a])-(expected[b]-expected[a]))*1000)

print(f"{args.split}, {len(excerpts)} records. R matched/reference/detected in annotated span: {r_matched}/{r_reference}/{r_detected}.")
for key in ["pOnset","pPeak","qrsOnset","rPeak","qrsEnd","tPeak","tEnd","PR","QRS","QT"]:
    values = errors[key]
    if values:
        absolute = sorted(map(abs, values))
        print(f"{key:9s} available/reference={len(values)}/{total[key]}, median absolute error={statistics.median(absolute):.1f} ms, "
              f"90th percentile={absolute[round(.90*(len(absolute)-1))]:.1f} ms, median signed error={statistics.median(values):+.1f} ms")
print("PVC record-level comparison with the full-record diagnosis (TP/FN/FP/TN):",
      pvc[True,True], pvc[True,False], pvc[False,True], pvc[False,False])

print("Sinus-origin suggestion vs explicit rhythm header (suggested/missed/extra/other):",
      sinus[True,True], sinus[True,False], sinus[False,True], sinus[False,False])
