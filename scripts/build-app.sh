#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
identity=${CODESIGN_IDENTITY:--}
swift build -c release --product DockPreview
bin_dir=$(swift build -c release --show-bin-path)
mkdir -p build
stage=$(mktemp -d "$PWD/build/.stage.XXXXXX")
trap 'find "$stage" -depth -delete' EXIT
bundle="$stage/DockPreview.app"
mkdir -p "$bundle/Contents/MacOS" "$bundle/Contents/Resources"
install -m 755 "$bin_dir/DockPreview" "$bundle/Contents/MacOS/DockPreview"
install -m 644 Packaging/Info.plist "$bundle/Contents/Info.plist"
install -m 644 Packaging/AppIcon.icns "$bundle/Contents/Resources/AppIcon.icns"
signing_options=(--force --sign "$identity")
if [[ "$identity" == "-" ]]; then
    signing_options+=(--timestamp=none)
fi
codesign "${signing_options[@]}" "$bundle"
codesign --verify --strict "$bundle"
# Replace only the application produced by this script, after signing succeeds.
if [[ -e build/DockPreview.app ]]; then
    mv build/DockPreview.app "$stage/previous.app"
fi
if ! mv "$bundle" build/DockPreview.app; then
    [[ ! -e "$stage/previous.app" ]] || mv "$stage/previous.app" build/DockPreview.app
    exit 1
fi
echo "$PWD/build/DockPreview.app"
