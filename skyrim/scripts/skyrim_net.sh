#!/bin/bash
# skyrim_net.sh
# Auto-detects the default network interface and prints current
# throughput as "down KB/s / up KB/s". Uses a 1-second sysfs byte
# counter diff so it works the same on wired, wifi, whatever.

IFACE="$(ip route 2>/dev/null | awk '/^default/ {print $5; exit}')"

if [[ -z "$IFACE" || ! -d "/sys/class/net/$IFACE" ]]; then
  echo "N/A"
  exit 0
fi

R1=$(cat "/sys/class/net/$IFACE/statistics/rx_bytes")
T1=$(cat "/sys/class/net/$IFACE/statistics/tx_bytes")
sleep 1
R2=$(cat "/sys/class/net/$IFACE/statistics/rx_bytes")
T2=$(cat "/sys/class/net/$IFACE/statistics/tx_bytes")

down=$(( (R2 - R1) / 1024 ))
up=$(( (T2 - T1) / 1024 ))

echo "${down}KB/s / ${up}KB/s"
