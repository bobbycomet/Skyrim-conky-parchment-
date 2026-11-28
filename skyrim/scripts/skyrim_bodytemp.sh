#!/bin/bash
# skyrim_bodytemp.sh - Fixed version

# printf and awk format numbers according to LC_NUMERIC, so under a
# decimal-comma locale (ru_RU, de_DE, ...) "78.4" is an invalid number.
# LC_ALL rather than LC_NUMERIC, since an LC_ALL set by the user would
# override LC_NUMERIC.
export LC_ALL=C

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

cpu="$("$SCRIPT_DIR/skyrim_temp.sh")"
gpu="$("$SCRIPT_DIR/skyrim_gpu_temp.sh")"

ram="N/A"
if command -v sensors &>/dev/null; then
  # `sensors` prints one block per chip: a header line with the chip name
  # (e.g. "spd5118-i2c-1-50", "jc42-i2c-0-18"), an "Adapter:" line, then
  # "label: +NN.N°C" readings. Grepping for "spd" alone matches the header,
  # which has no reading, so remember the current chip and take the first
  # temperature reading that belongs to a memory chip (or carries a
  # memory-like label).
  ram_reading="$(sensors 2>/dev/null | awk '
    /^[[:space:]]*$/ { chip = ""; next }
    !/^[[:space:]]/ && !/:/ { chip = tolower($0); next }
    {
      line = tolower($0)
      if (chip !~ /spd5118|jc42|dimm|dram/ && line !~ /^(dimm|sodimm|dram|memory)[^:]*:/) next
      if (!match($0, /:[[:space:]]*[+-]?[0-9]+(\.[0-9]+)?°C/)) next
      value = substr($0, RSTART + 1, RLENGTH - 1)
      gsub(/[^0-9.-]/, "", value)
      print value
      exit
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
