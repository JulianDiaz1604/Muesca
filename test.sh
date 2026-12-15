#!/bin/bash
# Corre las pruebas. Con Command Line Tools hay que indicar el plugin de Testing.
set -euo pipefail
cd "$(dirname "$0")"

PLUGINS="$(xcode-select -p)/usr/lib/swift/host/plugins/testing"
if [ -d "$PLUGINS" ]; then
    swift test --no-parallel -Xswiftc -plugin-path -Xswiftc "$PLUGINS" "$@"
else
    swift test --no-parallel "$@"
fi
