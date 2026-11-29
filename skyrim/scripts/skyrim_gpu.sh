#!/bin/bash
# skyrim_gpu.sh
# Detects the active GPU vendor (NVIDIA / AMD / Intel) and prints
# a single integer utilization percentage (0-100). Falls back to
# 0 if nothing can be read, so the conky bar never breaks.

# printf and awk format numbers according to LC_NUMERIC, so under a
# decimal-comma locale (ru_RU, de_DE, ...) "78.4" is an invalid number.
# LC_ALL rather than LC_NUMERIC, since an LC_ALL set by the user would
# override LC_NUMERIC.
export LC_ALL=C

get_nvidia() {
  command -v nvidia-smi &>/dev/null || return 1
  nvidia-smi --query-gpu=utilization.gpu --format=csv,noheader,nounits 2>/dev/null | head -n1
}

get_amd() {
  # amdgpu exposes a ready-made busy percentage in sysfs, no extra
  # tools required. vendor id 0x1002 == AMD/ATI.
  for card in /sys/class/drm/card[0-9]*/device; do
    [[ -f "$card/vendor" ]] || continue
    if [[ "$(cat "$card/vendor" 2>/dev/null)" == "0x1002" && -f "$card/gpu_busy_percent" ]]; then
      cat "$card/gpu_busy_percent"
      return 0
    fi
  done
  return 1
}

get_intel() {
  # Newer i915/Xe drivers expose engine busy stats via intel_gpu_top.
  # Requires the intel-gpu-tools package; some systems need root, in
  # which case this will just fail silently and we fall through.
  command -v intel_gpu_top &>/dev/null || return 1
  intel_gpu_top -o - -s 500 -n 1 2>/dev/null \
    | grep -m1 -i "render" \
    | grep -oE '[0-9]+(\.[0-9]+)?%' \
    | head -n1 \
    | tr -d '%'
}

result="$(get_nvidia)"
if [[ -n "$result" ]]; then
  printf "%.0f\n" "$result"
  exit 0
fi

result="$(get_amd)"
if [[ -n "$result" ]]; then
  printf "%.0f\n" "$result"
  exit 0
fi

result="$(get_intel)"
if [[ -n "$result" ]]; then
  printf "%.0f\n" "$result"
  exit 0
fi

echo "0"
