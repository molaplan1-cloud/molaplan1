#!/bin/bash
# Release assets of the Molaplan ILP device firmware (run from firmware/molaplan-ilp after `pio run -e esp32`):
#   molaplan-ilp-esp32.bin            app image (signed OTA)
#   molaplan-ilp-esp32-factory.bin    full flash image for the factory USB flash at 0x0
#   molaplan-ilp-esp32.manifest.json  signed OTA manifest (only when BRIDGE_OTA_SIGNING_KEY is set)
# Usage: tools/make_release.sh <version> <download base url>
set -euo pipefail
ver="$1"; base="$2"
b=.pio/build/esp32
fw="$HOME/.platformio/packages/framework-arduinoespressif32"
mkdir -p dist
cp "$b/firmware.bin" dist/molaplan-ilp-esp32.bin
pio="${PIO:-pio}"
"$pio" pkg exec --package tool-esptoolpy -- esptool.py --chip esp32 merge_bin -o dist/molaplan-ilp-esp32-factory.bin \
  --flash_mode dio --flash_freq 40m --flash_size 4MB \
  0x1000 "$b/bootloader.bin" 0x8000 "$b/partitions.bin" 0xe000 "$fw/tools/partitions/boot_app0.bin" \
  0x10000 "$b/firmware.bin"
size=$(stat -c %s dist/molaplan-ilp-esp32.bin)
if [ "$size" -gt $((0x1E0000)) ]; then echo "image too large for the A/B slot: $size" >&2; exit 1; fi
if [ -n "${BRIDGE_OTA_SIGNING_KEY:-}" ]; then
  python3 ../molaplan-bridge/tools/sign_ota.py --product ilp dist/molaplan-ilp-esp32.bin "$ver" "$base/molaplan-ilp-esp32.bin" \
    > dist/molaplan-ilp-esp32.manifest.json
  echo "signed manifest written"
else
  echo "::warning::BRIDGE_OTA_SIGNING_KEY not set – no OTA manifest"
fi
ls -l dist
