#!/bin/bash
# skyrim_gpu_temp.sh
# Prints GPU temperature in whole degrees Celsius, or "N/A" if it can't
# be read. Used by skyrim_bodytemp.sh to fold GPU heat into the "Body
# Temp" stat alongside CPU (and RAM, where available).

# printf and awk format numbers according to LC_NUMERIC, so under a
# decimal-comma locale (ru_RU, de_DE, ...) "78.4" is an invalid number.
# LC_ALL rather than LC_NUMERIC, since an LC_ALL set by the user would
# override LC_NUMERIC.
export LC_ALL=C

get_nvidia_temp() {
  command -v nvidia-smi &>/dev/null || return 1
  nvidia-smi --query-gpu=temperature.gpu --format=csv,noheader,nounits 2>/dev/null | head -n1
}

get_amd_temp() {
  # vendor id 0x1002 == AMD/ATI. amdgpu exposes temp1_input (millidegrees C)
  # under the card's hwmon subdirectory.
  for card in /sys/class/drm/card[0-9]*/device; do
    [[ -f "$card/vendor" ]] || continue
    if [[ "$(cat "$card/vendor" 2>/dev/null)" == "0x1002" ]]; then
      for hwmon in "$card"/hwmon/hwmon*/temp1_input; do
        [[ -f "$hwmon" ]] || continue
        echo $(( $(cat "$hwmon") / 1000 ))
        return 0
      done
    fi
  done
  return 1
}

get_intel_temp() {
  # vendor id 0x8086 == Intel. Newer i915/Xe drivers sometimes expose a
  # hwmon temp node the same way amdgpu does; not guaranteed on all
  # kernels/drivers, so this is best-effort and quietly falls through.
  for card in /sys/class/drm/card[0-9]*/device; do
    [[ -f "$card/vendor" ]] || continue
    if [[ "$(cat "$card/vendor" 2>/dev/null)" == "0x8086" ]]; then
      for hwmon in "$card"/hwmon/hwmon*/temp1_input; do
        [[ -f "$hwmon" ]] || continue
        echo $(( $(cat "$hwmon") / 1000 ))
        return 0
      done
    fi
  done
  return 1
}

result="$(get_nvidia_temp)"
if [[ -n "$result" ]]; then
  printf "%.0f\n" "$result"
  exit 0
fi

result="$(get_amd_temp)"
if [[ -n "$result" ]]; then
  echo "$result"
  exit 0
fi

result="$(get_intel_temp)"
if [[ -n "$result" ]]; then
  echo "$result"
  exit 0
fi

echo "N/A"
