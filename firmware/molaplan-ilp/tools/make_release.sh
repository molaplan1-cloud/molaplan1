#!/bin/bash
# Release assets of the Molaplan ILP device firmware, one set per board. Run from firmware/molaplan-ilp after
# `pio run -e esp32` and `pio run -e xiao_c3` (a board whose build is missing is skipped):
#   molaplan-ilp-<board>.bin            app image (signed OTA)
#   molaplan-ilp-<board>-factory.bin    full flash image for the factory USB flash at 0x0
#   molaplan-ilp-<board>.manifest.json  signed OTA manifest bound to the board (only when BRIDGE_OTA_SIGNING_KEY is set)
# <board> = esp32 (classic ESP32, env esp32) | xiao-c3 (Seeed XIAO ESP32-C3, env xiao_c3)
# Usage: tools/make_release.sh <version> <download base url>
set -euo pipefail
ver="$1"; base="$2"
fw="$HOME/.platformio/packages/framework-arduinoespressif32"
mkdir -p dist
pio="${PIO:-pio}"
made=0
# board id | pio env | esptool chip | bootloader offset | flash freq
for spec in "esp32|esp32|esp32|0x1000|40m" "xiao-c3|xiao_c3|esp32c3|0x0|80m"; do
  IFS='|' read -r id env chip bl freq <<<"$spec"
  b=".pio/build/$env"
  [ -f "$b/firmware.bin" ] || { echo "skipping $id (no build in $b)"; continue; }
  cp "$b/firmware.bin" "dist/molaplan-ilp-$id.bin"
  "$pio" pkg exec --package tool-esptoolpy -- esptool.py --chip "$chip" merge_bin -o "dist/molaplan-ilp-$id-factory.bin" \
    --flash_mode dio --flash_freq "$freq" --flash_size 4MB \
    "$bl" "$b/bootloader.bin" 0x8000 "$b/partitions.bin" 0xe000 "$fw/tools/partitions/boot_app0.bin" \
    0x10000 "$b/firmware.bin"
  size=$(stat -c %s "dist/molaplan-ilp-$id.bin")
  if [ "$size" -gt $((0x1E0000)) ]; then echo "image too large for the A/B slot: $id $size" >&2; exit 1; fi
  if [ -n "${BRIDGE_OTA_SIGNING_KEY:-}" ]; then
    python3 ../molaplan-bridge/tools/sign_ota.py --product ilp --board "$id" "dist/molaplan-ilp-$id.bin" "$ver" \
      "$base/molaplan-ilp-$id.bin" > "dist/molaplan-ilp-$id.manifest.json"
    echo "signed manifest written for $id"
  else
    echo "::warning::BRIDGE_OTA_SIGNING_KEY not set – no OTA manifest for $id"
  fi
  made=$((made + 1))
done
[ "$made" -gt 0 ] || { echo "no ILP build found" >&2; exit 1; }
ls -l dist
