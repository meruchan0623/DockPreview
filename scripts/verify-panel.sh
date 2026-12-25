#!/bin/bash
set -euo pipefail

if [[ $# -gt 1 ]]; then
  printf 'Usage: %s [synthetic-preview.png]\n' "$0" >&2
  exit 64
fi

project="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
build_dir="$(mktemp -d "${TMPDIR:-/tmp}/dock-preview-panel.XXXXXX")"
trap 'rm -f -- "$build_dir/verify-panel" && rmdir -- "$build_dir"' EXIT

xcrun swiftc -I "$project/Sources/SingleWindowActivation" -swift-version 5 -target "$(uname -m)-apple-macosx14.0" \
  "$project/Sources/DockPreview/PreviewPanel.swift" \
  "$project/Sources/DockPreview/LocalizedStrings.swift" \
  "$project/Sources/DockPreview/Preferences.swift" \
  "$project/Sources/DockPreview/WindowCapture.swift" \
  "$project/Sources/DockPreview/WindowPeek.swift" \
  "$project/Sources/DockPreview/DockAccess.swift" \
  "$project/Tests/NativeFixtures/PreviewPanelHarness.swift" \
  -o "$build_dir/verify-panel"

"$build_dir/verify-panel" "$@"
