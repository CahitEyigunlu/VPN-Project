#!/usr/bin/env bash
set -Eeuo pipefail

# Run every shell script starting with "0" in natural order.
# - Makes them executable
# - Skips itself (00_work.sh)

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
SELF_PATH="$(realpath "${BASH_SOURCE[0]}")"
cd "$SCRIPT_DIR"

shopt -s nullglob

# Ensure executability
chmod +x 0*.sh || true

# Collect and sort
mapfile -t SCRIPTS < <(printf '%s\n' 0*.sh | sort -V)

if [[ ${#SCRIPTS[@]} -eq 0 ]]; then
  echo "[INFO] No scripts matching '0*.sh' found."
  exit 0
fi

for s in "${SCRIPTS[@]}"; do
  if [[ "$(realpath "$s")" == "$SELF_PATH" ]]; then
    continue
  fi
  echo "[RUN] ./$s"
  "./$s"
  echo "[OK ] $s"
done

echo "[DONE] All 0*.sh scripts executed."
