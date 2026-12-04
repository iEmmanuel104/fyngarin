#!/usr/bin/env bash
# Lints Swift sources with the toolchain's swift-format. Pass --fix to rewrite files.
set -euo pipefail
cd "$(dirname "$0")/.."
PATHS=(Sources Tests App/Sources)
if [[ "${1:-}" == "--fix" ]]; then
  swift format format --in-place --recursive "${PATHS[@]}"
else
  swift format lint --strict --recursive "${PATHS[@]}"
fi
