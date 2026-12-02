#!/bin/bash

query=$(/usr/bin/sed -E 's/^[[:space:]]+//; s/[[:space:]]+$//' <<< "${1-}")

case "$query" in
  '')
    percent=80
    ;;
  80|85|90|95|100|80%|85%|90%|95%|100%)
    percent=${query%%%}
    ;;
  *)
    printf '%s\n' '{"items":[{"title":"Choose a native charge limit","subtitle":"Enter 80%, 85%, 90%, 95%, or 100%.","valid":false,"icon":{"path":"battery-80.png"}}]}'
    exit 0
    ;;
esac

printf '{"items":[{"title":"Set Battery Charge Limit to %s%%","subtitle":"Press Return to apply this limit","arg":"%s","icon":{"path":"battery-%s.png"}}]}\n' \
  "$percent" "$percent" "$percent"
