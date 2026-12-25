#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
developer=$(xcode-select -p)
plugin="$developer/usr/lib/swift/host/plugins/testing/libTestingMacros.dylib"
if [[ "$developer" == */CommandLineTools && -f "$plugin" ]]; then
    # The standalone CLT can omit the Testing macros plug-in from the compiler invocation.
    exec swift test --disable-xctest -Xswiftc -load-plugin-library -Xswiftc "$plugin" "$@"
fi
exec swift test --disable-xctest "$@"
