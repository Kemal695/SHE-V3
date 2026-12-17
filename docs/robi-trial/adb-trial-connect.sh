#!/usr/bin/env bash
# adb-trial-connect.sh — keep wireless ADB connected during the Robi trial,
# even when Android re-randomises the wireless-debugging port each session.
#
# Usage:
#   ./adb-trial-connect.sh                 # discover every paired phone via mDNS
#   ./adb-trial-connect.sh 192.168.1.42    # only connect that phone
#
# Why the port "keeps changing": Android 11+ "Wireless debugging" picks a
# random TCP port per pairing session. Two ways to stop chasing it:
#
#   A. Fixed port (survives wireless reconnects until the phone reboots):
#        plug the phone in over USB once, then:  adb tcpip 5555
#        after that always:                     adb connect PHONE_IP:5555
#
#   B. mDNS discovery (no cable): pair once from
#        Developer options -> Wireless debugging -> Pair device with pairing code
#          adb pair PHONE_IP:PAIRING_PORT CODE
#      then run this script whenever a phone drops — it reads the CURRENT
#      port from `adb mdns services` and reconnects automatically.
set -uo pipefail

TARGET_IP="${1:-}"

# Every _adb-tls._tcp service on the network (or just the target phone).
adb mdns services 2>/dev/null | awk -v target="$TARGET_IP" '
  /_adb-tls._tcp/ {
    for (i = 1; i <= NF; i++) {
      if ($i ~ /^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+:[0-9]+$/) {
        split($i, a, ":")
        if (target == "" || a[1] == target) print a[1], a[2]
      }
    }
  }' | sort -u | while read -r ip port; do
    echo "connecting $ip:$port"
    adb connect "$ip:$port"
  done

# Fallback: the classic fixed port, if `adb tcpip 5555` was ever used.
if [ -n "$TARGET_IP" ]; then
  adb connect "$TARGET_IP:5555" 2>/dev/null
fi

echo '--- devices ---'
adb devices -l

if ! adb devices | awk 'NR>1 && $2=="device" {found=1} END{exit !found}'; then
  cat <<'EOF'
No wireless device connected. Either:
  1. plug the phone in over USB once and run:  adb tcpip 5555
     then rerun:  ./adb-trial-connect.sh PHONE_IP
  2. or pair once (Developer options -> Wireless debugging ->
     Pair device with pairing code):  adb pair PHONE_IP:PAIR_PORT CODE
EOF
  exit 1
fi
