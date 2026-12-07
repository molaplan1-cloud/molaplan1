#!/usr/bin/env python3
"""Sign a Molaplan Bridge firmware image and write its OTA manifest.

  BRIDGE_OTA_SIGNING_KEY=<base64 32-byte Ed25519 seed> \
    python3 tools/sign_ota.py firmware.bin 0.8.0 https://…/molaplan-bridge-0.8.0.bin > manifest.json

The key is read only from the environment (in CI: the repository secret). The signed message is
  molaplan-bridge-ota|v1|<version>|<code>|<size>|<sha256 hex>
(molaplan-ilp-ota|… with --product ilp) which the device checks against the public key compiled into it (lib/mpcore/src/mp_ota_key.cpp).

Molaplan ILP images are bound to their board (classic ESP32 "esp32", Seeed XIAO ESP32-C3 "xiao-c3"):
  … sign_ota.py --product ilp --board xiao-c3 firmware.bin 1.2.0 https://…/molaplan-ilp-xiao-c3.bin
adds "board" and "sig2" to the manifest; sig2 signs
  molaplan-ilp-ota|v2|<board>|<version>|<code>|<size>|<sha256 hex>
Devices from 1.2.0 on accept only a manifest whose board equals their own and whose sig2 verifies. For the
classic board "sig" stays the legacy v1 signature (devices older than 1.2.0 still update); for every other
board "sig" = sig2, so an older classic device can never accept it."""
import base64, hashlib, json, os, sys

from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey


def version_code(v):
    a, b, c = (list(map(int, v.split(".")[:3])) + [0, 0, 0])[:3]
    return a * 10000 + b * 100 + c


def b64url(b):
    return base64.urlsafe_b64encode(b).decode().rstrip("=")


def manifest(image, version, url, seed, product="bridge", board=None):
    sha = hashlib.sha256(image).hexdigest()
    code = version_code(version)
    msg = f"molaplan-{product}-ota|v1|{version}|{code}|{len(image)}|{sha}".encode()
    key = Ed25519PrivateKey.from_private_bytes(seed)
    m = {"version": version, "code": code, "size": len(image), "sha256": sha, "sig": b64url(key.sign(msg)), "url": url}
    if board:
        msg2 = f"molaplan-{product}-ota|v2|{board}|{version}|{code}|{len(image)}|{sha}".encode()
        m["board"] = board
        m["sig2"] = b64url(key.sign(msg2))
        if board != "esp32":
            m["sig"] = m["sig2"]
    return m


def main():
    args = sys.argv[1:]
    product, board = "bridge", None
    if args[:1] == ["--product"] and len(args) >= 2:
        product, args = args[1], args[2:]  # "ilp": the Molaplan ILP device (signed text molaplan-ilp-ota|v1|…)
    if args[:1] == ["--board"] and len(args) >= 2:
        board, args = args[1], args[2:]
        if product != "ilp" or board not in ("esp32", "xiao-c3"):
            sys.exit(__doc__)
    if len(args) != 3 or product not in ("bridge", "ilp"):
        sys.exit(__doc__)
    raw = os.environ.get("BRIDGE_OTA_SIGNING_KEY", "").strip()
    if not raw:
        sys.exit("BRIDGE_OTA_SIGNING_KEY is not set")
    seed = base64.b64decode(raw + "=" * (-len(raw) % 4), altchars=b"-_" if ("-" in raw or "_" in raw) else None)
    if len(seed) != 32:
        sys.exit("BRIDGE_OTA_SIGNING_KEY must be a base64 32-byte seed")
    with open(args[0], "rb") as f:
        image = f.read()
    print(json.dumps(manifest(image, args[1], args[2], seed, product, board), indent=1))


if __name__ == "__main__":
    main()
