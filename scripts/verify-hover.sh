#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ $# -gt 1 || ( "${1:-direct}" != direct && "${1:-direct}" != ls && "${1:-direct}" != installed ) ]]; then
    echo "Usage: $0 [direct|ls|installed]" >&2; exit 64
fi
fixture_id=local.codex.DockPreviewAXFixture
if pgrep -f '/DockPreview.app/Contents/MacOS/DockPreview([[:space:]]|$)' >/dev/null ||
   pgrep -f '/DockPreview (AX|Cover) Fixture.app/Contents/MacOS/DockPreviewAXFixture([[:space:]]|$)' >/dev/null; then
    echo 'Stop existing DockPreview and fixture processes before running.' >&2; exit 1
fi
work=$(mktemp -d "${TMPDIR:-/tmp}/dock-preview-hover.XXXXXX")
app_pid= fixture_pid= cover_pid=
cleanup() {
    [[ -z "$cover_pid" ]] || kill "$cover_pid" 2>/dev/null || true
    [[ -z "$fixture_pid" ]] || kill "$fixture_pid" 2>/dev/null || true
    [[ -z "$app_pid" ]] || kill "$app_pid" 2>/dev/null || true
    rm -rf "$work"
}
trap cleanup EXIT
bundle="$work/DockPreview AX Fixture.app"
mkdir -p "$bundle/Contents/MacOS"
cat > "$bundle/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?><!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd"><plist version="1.0"><dict><key>CFBundleIdentifier</key><string>$fixture_id</string><key>CFBundleName</key><string>DockPreview AX Fixture</string><key>CFBundleExecutable</key><string>DockPreviewAXFixture</string><key>CFBundlePackageType</key><string>APPL</string></dict></plist>
PLIST
swiftc -parse-as-library scripts/fixtures/HoverFixture.swift -o "$bundle/Contents/MacOS/DockPreviewAXFixture"
swiftc scripts/fixtures/HoverProbe.swift -o "$work/probe"
codesign -s - "$bundle"
cover="$work/DockPreview Cover Fixture.app"
ditto "$bundle" "$cover"
/usr/libexec/PlistBuddy -c 'Set :CFBundleIdentifier local.codex.DockPreviewCoverFixture' \
    -c 'Set :CFBundleName DockPreview Cover Fixture' "$cover/Contents/Info.plist"
codesign -f -s - "$cover"
display_option=--primary
if [[ "${DOCKPREVIEW_TEST_SECONDARY:-0}" == 1 ]]; then display_option=--secondary; fi
"$bundle/Contents/MacOS/DockPreviewAXFixture" "$display_option" & fixture_pid=$!
sleep 2
app_bundle=build/DockPreview.app
app_arguments=(-togglesSingleWindowOnDockClick YES -showsWindowOnThumbnailHover YES)
if [[ "${1:-direct}" == installed ]]; then app_bundle=/Applications/DockPreview.app; fi
if [[ "${1:-direct}" != direct ]]; then
    open -n "$app_bundle" --args "${app_arguments[@]}"
    sleep 2
    app_pid=$(pgrep -f '/DockPreview.app/Contents/MacOS/DockPreview([[:space:]]|$)')
else
    "$app_bundle/Contents/MacOS/DockPreview" "${app_arguments[@]}" & app_pid=$!
fi
sleep 2
"$work/probe" "$app_pid" permissions
"$cover/Contents/MacOS/DockPreviewAXFixture" --cover "$display_option" & cover_pid=$!
sleep 1
open -a "$cover"
if [[ "${DOCKPREVIEW_TEST_FAST_CLICK_ONLY:-0}" == 1 ]]; then
    "$work/probe" "$app_pid" fast-click
    exit
fi
"$work/probe" "$app_pid" hover
kill "$cover_pid"; wait "$cover_pid" 2>/dev/null || true; cover_pid=
if [[ "${DOCKPREVIEW_TEST_FULLSCREEN:-0}" == 1 ]]; then
    "$work/probe" "$app_pid" fullscreen
fi
kill "$fixture_pid"; wait "$fixture_pid" 2>/dev/null || true; fixture_pid=
"$bundle/Contents/MacOS/DockPreviewAXFixture" --single & fixture_pid=$!
sleep 2
"$work/probe" "$app_pid" single
open "$app_bundle"
sleep 1
"$work/probe" "$app_pid" settings
