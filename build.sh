#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
case "$(uname -m)" in
    arm64) ;;
    *) echo "Apfel Leitstelle requires Apple Silicon." >&2; exit 1 ;;
esac

build_dir="$PWD/.build"
export CLANG_MODULE_CACHE_PATH="$build_dir/cache/clang"
mkdir -p "$CLANG_MODULE_CACHE_PATH" "$PWD/dist"
build_flags=(--arch arm64 -c release --disable-sandbox --manifest-cache local --cache-path "$build_dir/cache" -debug-info-format none)
swift build "${build_flags[@]}"
binary_dir="$(swift build "${build_flags[@]}" --show-bin-path)"
staging="$(mktemp -d "$build_dir/package.XXXXXX")"
trap 'rm -rf "$staging"' EXIT
bundle="$staging/Apfel Leitstelle.app"
mkdir -p "$bundle/Contents/MacOS" "$bundle/Contents/Resources"
install -m 755 "$binary_dir/ApfelLeitstelle" "$bundle/Contents/MacOS/ApfelLeitstelle"
cp Packaging/Info.plist "$bundle/Contents/Info.plist"
swift Packaging/Icon.swift "$bundle/Contents/Resources/AppIcon.icns"
codesign --force --sign - "$bundle"
codesign --verify --strict "$bundle"
ditto "$bundle" "$PWD/dist/Apfel Leitstelle.app"
echo "Built $PWD/dist/Apfel Leitstelle.app"
