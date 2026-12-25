#!/usr/bin/env bash
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
workdir="$(mktemp -d "${TMPDIR:-/tmp}/dockpreview-capture.XXXXXXXX")"
probe="$workdir/CaptureSmoke"
ready="$workdir/ready"
fixture_pid=""
probe_pid=""

cleanup() {
    for pid in "$probe_pid" "$fixture_pid"; do
        if [[ -n "$pid" ]]; then
            kill "$pid" 2>/dev/null || true
            wait "$pid" 2>/dev/null || true
        fi
    done
    for path in "$probe" "$ready"; do
        if [[ -e "$path" ]]; then unlink "$path"; fi
    done
    rmdir "$workdir"
}
trap cleanup EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM

xcrun --sdk macosx swiftc -swift-version 5 -target "$(uname -m)-apple-macosx14.0" -parse-as-library \
    "$root/Sources/DockPreview/WindowCapture.swift" "$root/scripts/fixtures/CaptureSmoke.swift" -o "$probe"

"$probe" preflight
"$probe" fixture "$ready" &
fixture_pid=$!
for ((attempt = 0; attempt < 100; attempt++)); do
    if [[ -f "$ready" ]]; then break; fi
    if ! kill -0 "$fixture_pid" 2>/dev/null; then break; fi
    sleep 0.05
done
if [[ ! -f "$ready" ]]; then
    echo "The temporary test windows did not open." >&2
    exit 1
fi

"$probe" verify "$fixture_pid" &
probe_pid=$!
status=0
wait "$probe_pid" || status=$?
probe_pid=""
exit "$status"
