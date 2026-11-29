# ECGWorkbench

ECGWorkbench is a native macOS app for studying single-lead ECGs exported as PDFs from Apple Health. Open a recording to see where each interval was measured, compare beat shapes, and correct landmarks on the calibrated waveform. The app runs locally and its interface is in Simplified Chinese.

## Build and open

Requires macOS 14 or later and a Swift 6 toolchain. From the repository root, run the following commands.

~~~sh
bash Scripts/build-app.sh
open Build/ECGWorkbench.app
~~~

Drag an original Apple Health ECG PDF into the window, or press **Command-O**. The importer checks paper speed, gain, sampling frequency, and the spacing of the vector trace. It flags samples outside the visible strip. Image-only or unsupported PDFs can still be viewed as documents.

## Review a recording

- **Overview.** Compare the classification printed by Apple with the app's rhythm assessment. Review heart rate, interval medians, adult reference notes, and the number of measurable beats.
- **Waveform.** Inspect automatic P onset and peak, QRS onset and end, R peak, and T peak and end. Drag a landmark to revise a measurement. The app retains the automatic value for comparison and restores edits when you reopen the same PDF.
- **Beat table.** Inspect individual RR, PR, QRS, QT, and QTc values, their ranges, and reasons for missing measurements. Switch between Framingham, Fridericia, and Bazett correction. The default is Framingham, using the preceding RR interval.
- **Findings.** Select a flagged beat to inspect its timing, morphology, and neighbors. A premature wide complex and a beat meeting the app's criteria for suspected PVC have separate labels.
- **Heart rate variability.** Compare screened intervals with all measurable RR intervals. The app reports interval counts, consecutive pairs, RMSSD, interval SD, SDSD, CV, the proportion of successive differences over 50 ms, and Poincaré SD1 and SD2. Selecting a chart point takes you to its source. Gaps break consecutive pairs. A 30-second recording supports only a brief description of variability.

The interval reference notes include measurement conventions and applicability at the point of use. For background, see the [AHA/ACCF/HRS QT statement](https://doi.org/10.1161/CIRCULATIONAHA.108.191096), the [HRV Task Force report](https://doi.org/10.1161/01.CIR.93.5.1043), and [Apple's ECG guidance](https://support.apple.com/en-us/120278).

## Personal profile and local AI

The optional profile provides context for review and supports the adult Life’s Essential 8 score for ages 20 and older. Eight equally weighted components describe longer-term cardiovascular health. ECG findings are assessed separately. When low BMI requires individual assessment, the app can display the possible overall score range and accept an existing clinician-assigned component score. [AHA scoring method](https://doi.org/10.1161/CIR.0000000000001078)

For optional AI interpretation, run Ollama on the same Mac with the local model **qwen3.8:27b-mlx** installed. The app checks the exact model on the loopback interface at **127.0.0.1:11434**. Choose AI review, optionally describe the circumstances of the recording, and start generation. The model receives the saved profile, Apple and local findings, beat measurements, landmark corrections, HRV, and measurement limitations. A vision-capable model also receives a redrawn calibrated waveform. Text appears as it is generated. The app saves the finished interpretation after checking its structure and selected evidence constraints.

Profile information, corrections, and AI reports are stored under **~/Library/Application Support/ECGWorkbench/**. Core analysis and waveform review work without Ollama. Keep personal recordings and medical information out of public issues and pull requests.

## Validation and limitations

ECGWorkbench is intended for study and manual review. Its clinical diagnostic accuracy on Apple Watch PDFs has not been established.

The Lead I benchmark uses PhysioNet LUDB v1.0.1. Odd-numbered records formed the development set and even-numbered records formed the 100-record holdout. Within annotated regions, 921 of 923 reference peaks matched within ±100 ms, with 921 detections. Error statistics below include beats for which both the reference and the program supplied the endpoints. [LUDB dataset](https://physionet.org/content/ludb/1.0.1/)

| Holdout interval | Measurable / annotated beats | Median absolute error | 90th percentile absolute error |
| --- | ---: | ---: | ---: |
| PR | 500 / 711 | 20 ms | 62 ms |
| QRS | 912 / 923 | 14 ms | 40 ms |
| QT | 703 / 827 | 20 ms | 40 ms |

The app assigned a sinus-origin label to 31 of 92 holdout records labeled sinus and to none of the eight other holdout records. At record level, it flagged suspected PVCs in 2 of 3 positive holdout records and 0 of 97 negative records. Across both sets it flagged only 2 of 7 positive records. An unflagged record can contain PVCs.

## Reproduce the checks

~~~sh
swift run ecg-verify --check-pdf-clipping
swift run ecg-verify --check-rhythms
swift run ecg-verify --check-hrv
swift run ecg-verify --check-health
swift run ecg-verify --check-ai-contract
~~~

To inspect your own local PDF or exercise the installed Ollama model, pass a local path.

~~~sh
swift run ecg-verify "/path/to/your-ecg.pdf"
swift run ecg-verify --check-local-ai "/path/to/your-ecg.pdf"
~~~

To reproduce the holdout analysis, download the official LUDB v1.0.1 ZIP and run the benchmark against it.

~~~sh
swift build -c release --product ecg-verify
python3 Scripts/evaluate-ludb.py /path/to/ludb-1.0.1.zip "$(swift build -c release --show-bin-path)/ecg-verify" --split holdout
~~~

Core analysis lives in **Sources/ECGCore**, the SwiftUI app in **Sources/ECGWorkbench**, and validation in **Sources/ECGVerify**.

## License

Released under the [MIT License](LICENSE).
