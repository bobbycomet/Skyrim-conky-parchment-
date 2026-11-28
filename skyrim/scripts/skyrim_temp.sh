#!/bin/bash
# skyrim_temp.sh - Fixed for AMD Ryzen (Tctl) + general robustness

# printf and awk format numbers according to LC_NUMERIC, so under a
# decimal-comma locale (ru_RU, de_DE, ...) "78.4" is an invalid number.
# LC_ALL rather than LC_NUMERIC, since an LC_ALL set by the user would
# override LC_NUMERIC.
export LC_ALL=C

try_sensors_label() {
  command -v sensors &>/dev/null || return 1
  local line temp
  # Prioritize AMD Ryzen Tctl, then other common CPU sensors
  line="$(sensors 2>/dev/null | grep -E "Tctl:|Tdie:" | head -n1 \
    || sensors 2>/dev/null | grep -E "k10temp.*Tctl|Package id 0:|CPU Temperature" | head -n1 \
    || sensors 2>/dev/null | grep -m1 -E "temp[0-9]+:")"
  [[ -n "$line" ]] || return 1
  temp="$(sed -E 's/^[^:]*:[[:space:]]*\+?(-?[0-9]+(\.[0-9]+)?).*/\1/' <<< "$line")"
  [[ "$temp" =~ ^-?[0-9]+(\.[0-9]+)?$ ]] || return 1
  printf "%.0f\n" "$temp"
}

try_sensors_core_average() {
  command -v sensors &>/dev/null || return 1
  local avg
  avg="$(sensors 2>/dev/null \
    | grep -E '^Core [0-9]+:' \
    | sed -E 's/^Core [0-9]+:[[:space:]]*\+?(-?[0-9]+(\.[0-9]+)?).*/\1/' \
    | awk '{s+=$1; c++} END {if (c>0) printf "%.0f", s/c}')"
  [[ -n "$avg" ]] || return 1
  echo "$avg"
}

try_hwmon_raw() {
  for hw in /sys/class/hwmon/hwmon*; do
    [[ -f "$hw/name" ]] || continue
    case "$(cat "$hw/name" 2>/dev/null)" in
      coretemp|k10temp|zenpower)
        for input in "$hw"/temp*_input; do
          [[ -f "$input" ]] || continue
          echo $(( $(cat "$input") / 1000 ))
          return 0
        done
        ;;
    esac
  done
  return 1
}

try_thermal_zone_typed() {
  for zone in /sys/class/thermal/thermal_zone*; do
    [[ -f "$zone/type" && -f "$zone/temp" ]] || continue
    case "$(cat "$zone/type" 2>/dev/null)" in
      x86_pkg_temp|cpu-thermal|cpu_thermal|soc_thermal|acpitz|Package|CPU)
        echo $(( $(cat "$zone/temp") / 1000 ))
        return 0
        ;;
    esac
  done
  return 1
}

for strategy in try_sensors_label try_sensors_core_average try_hwmon_raw try_thermal_zone_typed; do
  result="$($strategy)"
  if [[ -n "$result" ]]; then
    echo "$result"
    exit 0
  fi
done

if [[ -f /sys/class/thermal/thermal_zone0/temp ]]; then
  raw="$(cat /sys/class/thermal/thermal_zone0/temp)"
  echo $((raw / 1000))
  exit 0
fi

echo "N/A"
