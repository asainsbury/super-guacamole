#!/usr/bin/env bash
# Apply a config snippet file to the switch in config mode, then save it.
#   SWITCH_PASS='...' scripts/switch-apply.sh configs/switch-logging.cfg
# One CLI line per line; lines starting with '!' and blank lines are skipped.
# Prints any "% Invalid" / "% Incomplete" errors; exits 1 if there were any
# (in that case nothing is saved with write memory).
set -euo pipefail
cd "$(dirname "$0")/.."
F="${1:?config file}"
L=(); while IFS= read -r l; do L+=("$l"); done < <(grep -v '^[[:space:]]*!' "$F" | sed 's/^[[:space:]]*//' | grep -v '^$')
OUT=$(scripts/switch-cmd.sh 'configure terminal' "${L[@]}" 'end')
if echo "$OUT" | grep -aqE '^% |Invalid input|Incomplete command'; then
    echo "$OUT" | grep -aB2 -E '^% |Invalid input|Incomplete command'
    echo "errors applying $F: not saved" >&2; exit 1
fi
echo "applied $F (${#L[@]} lines)"
scripts/switch-cmd.sh 'write memory' | grep -a '\[OK\]'
