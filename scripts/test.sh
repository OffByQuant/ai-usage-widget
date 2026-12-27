#!/bin/sh
# Command Line Tools need to be told where the Swift Testing macros live.
cd "$(dirname "$0")/.." || exit 1
exec swift test -Xswiftc -plugin-path -Xswiftc /Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing "$@"
