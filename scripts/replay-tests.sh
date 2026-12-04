#!/usr/bin/env bash
# Replays every camera clip in Tests/Fixtures through the real pipeline and checks expectations.
#   Tests/Fixtures/tap-bright.mov + tap-bright.expect.json   {"clicks": [1, 1], "drags": [0, 0]}
# Each expectation is [min, max] for a ReplaySummary field. Exit code = number of failing clips.
set -uo pipefail
cd "$(dirname "$0")/.."
BIN="${FYNGARIN_BIN:-build/Fyngarin.app/Contents/MacOS/Fyngarin}"
[[ -x "$BIN" ]] || { echo "Build first: scripts/bundle.sh"; exit 1; }
shopt -s nullglob
clips=(Tests/Fixtures/*.mov Tests/Fixtures/*.mp4)
[[ ${#clips[@]} -gt 0 ]] || { echo "No fixtures yet (record clips in Settings ▸ Advanced ▸ Test clips)."; exit 0; }
failures=0
for clip in "${clips[@]}"; do
  expect="${clip%.*}.expect.json"
  summary="$("$BIN" --replay "$clip")" || { echo "✗ $clip (replay failed)"; failures=$((failures+1)); continue; }
  if [[ ! -f "$expect" ]]; then echo "? $clip (no expectations) $summary"; continue; fi
  if python3 -I - "$summary" "$expect" <<'PY'
import json, sys
summary = json.loads(sys.argv[1]); expect = json.load(open(sys.argv[2]))
bad = [f"{k}={summary.get(k)} not in {v}" for k, v in expect.items() if not (v[0] <= summary.get(k, 0) <= v[1])]
print(("  " + "; ".join(bad)) if bad else "", end="")
sys.exit(1 if bad else 0)
PY
  then echo "✓ $clip"; else echo " ✗ $clip"; failures=$((failures+1)); fi
done
exit $failures
