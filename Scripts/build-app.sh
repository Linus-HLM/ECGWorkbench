#!/bin/bash
set -euo pipefail

project="$(cd "$(dirname "$0")/.." && pwd)"
scratch="$project/.build"
configuration="${ECG_BUILD_CONFIGURATION:-release}"

mkdir -p "$scratch/module-cache"
export CLANG_MODULE_CACHE_PATH="$scratch/module-cache"

build_flags=(--package-path "$project" --scratch-path "$scratch"
    --cache-path "$scratch/swiftpm-cache" --config-path "$scratch/swiftpm-config"
    --security-path "$scratch/swiftpm-security" -c "$configuration")
if [[ "$configuration" = "release" ]]; then
    build_flags+=(-debug-info-format none)
fi
if [[ "${ECG_BUILD_WITHOUT_MANIFEST_SANDBOX:-0}" = "1" ]]; then
    build_flags+=(--disable-sandbox)
fi

swift build "${build_flags[@]}" --product ECGWorkbench
binary_directory="$(swift build "${build_flags[@]}" --show-bin-path)"
binary="$binary_directory/ECGWorkbench"

app="$project/Build/ECGWorkbench.app"
mkdir -p "$project/Build"
staging="$(mktemp -d "$scratch/app-stage.XXXXXX")"
trap 'rm -rf "$staging"' EXIT
bundle="$staging/ECGWorkbench.app"
mkdir -p "$bundle/Contents/MacOS" "$bundle/Contents/Resources"
install -m 755 "$binary" "$bundle/Contents/MacOS/ECGWorkbench"
install -m 644 "$project/Resources/Info.plist" "$bundle/Contents/Info.plist"

swift -module-cache-path "$scratch/module-cache" "$project/Scripts/MakeAppIcon.swift" \
    "$bundle/Contents/Resources/AppIcon.icns"
codesign --force --sign - "$bundle"
codesign --verify --strict "$bundle"

backup="$staging/Previous.app"
if [[ -e "$app" ]]; then
    mv "$app" "$backup"
fi
if ! mv "$bundle" "$app"; then
    if [[ -e "$backup" ]]; then
        mv "$backup" "$app"
    fi
    exit 1
fi
printf '\n%s\n' "$app"
