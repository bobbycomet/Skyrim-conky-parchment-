#!/bin/bash
# skyrim_bodytemp.sh - Fixed version

# Bash printf (and some awks) read numbers by LC_NUMERIC, so under a
# decimal-comma locale such as ru_RU or de_DE "78.4" is rejected.
export LC_ALL=C

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

cpu="$("$SCRIPT_DIR/skyrim_temp.sh")"
gpu="$("$SCRIPT_DIR/skyrim_gpu_temp.sh")"

ram="N/A"
if command -v sensors &>/dev/null; then
  ram_line="$(sensors 2>/dev/null | grep -m1 -iE 'dimm|spd|SODIMM|DRAM|Memory|temp')"
  if [[ -n "$ram_line" ]]; then
    ram_reading="$(sed -E 's/^[^:]*:[[:space:]]*\+?(-?[0-9]+(\.[0-9]+)?).*/\1/' <<< "$ram_line")"
    if [[ "$ram_reading" =~ ^-?[0-9]+(\.[0-9]+)?$ ]]; then
      ram="$ram_reading"
    fi
  fi
fi

sum=0
count=0
for v in "$cpu" "$gpu" "$ram"; do
  if [[ "$v" =~ ^[0-9]+(\.[0-9]+)?$ ]]; then
    sum=$(awk -v s="$sum" -v v="$v" 'BEGIN { printf "%.4f", s + v }')
    count=$((count + 1))
  fi
done

if [[ "$count" -eq 0 ]]; then
  echo "N/A"
  exit 0
fi

awk -v s="$sum" -v c="$count" 'BEGIN { printf "%.0f\n", s / c }'
