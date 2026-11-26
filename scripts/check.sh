#!/bin/sh
# Runs the six acceptance checks. See scripts/check.py and docs/contracts.md section 13.
cd "$(dirname "$0")/.." || exit 2
exec python3 scripts/check.py "$@"
