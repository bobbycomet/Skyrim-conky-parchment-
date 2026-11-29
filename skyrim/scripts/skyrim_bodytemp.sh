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
  # Each chip in `sensors -u` starts with an unindented name line (e.g.
  # "spd5118-i2c-1-50"), followed by "temp1:" feature lines and indented
  # "temp1_input: 41.250" values. The old grep stopped at the chip name,
  # which has no value. Take the first temperature input of a memory
  # chip instead; without one, RAM is left out of the average.
  ram_reading="$(sensors -u 2>/dev/null | awk '
    /^[^[:space:]][^:]*$/ { chip = tolower($0); label = ""; next }
    /^[^[:space:]].*:$/   { label = tolower($0); next }
    /^[[:space:]]+temp[0-9]+_input:/ {
      if (chip ~ /^(spd5118|jc42)-/ || label ~ /^(dimm|sodimm|dram|memory)/) { print $2; exit }
    }')"
  if [[ "$ram_reading" =~ ^-?[0-9]+(\.[0-9]+)?$ ]]; then
    ram="$ram_reading"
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
