#!/usr/bin/env bash
# Generated-option differential test for guard.sh (#168): every option of every wrapper and shell guard.sh unwraps, in
# every form and position, must give a wrapped gh call the verdict of the bare call. Logic: bin/guard-differential.py.
# Run: bash bin/test-guard-differential.sh   (GDIFF_SHOW=<n> prints up to n FAIL lines)
set -u
DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
exec python3 -I "$DIR/guard-differential.py" "$DIR/guard.sh"
