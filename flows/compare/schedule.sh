#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
for variant in gcc-tuned clang-base clang-tuned; do
    bash flows/compare/programs.sh "$variant"
done
python3 flows/compare/schedule.py
