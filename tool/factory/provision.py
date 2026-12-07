#!/usr/bin/env python3
"""Molaplan factory provisioning for sold devices (MPL-41).

For each device:
  1. (optional) flashes the factory image over USB (--flash molaplan-ilp-esp32-factory.bin),
  2. creates a unique device id, a per-device secret, an 8-digit setup code and a one-time claim code,
  3. writes id + secret + setup code to the device over the serial port (it accepts this only once),
  4. registers the device in the Molaplan account service as UNCLAIMED – only sha256 hashes of the
     secret and of the claim code are sent; plain secrets never leave this computer,
  5. writes a printable label (PNG + PDF) with the claim QR code, the claim code and the setup code.

Nothing is printed to the console that would let someone take over the device (codes go only to the
label files). Keep the labels like keys until they are on the device and its box.

Usage
  pip install -r tool/factory/requirements.txt
  MOLAPLAN_SUPABASE_TOKEN=… python3 tool/factory/provision.py --port /dev/ttyUSB0 \
      --flash dist/molaplan-ilp-esp32-factory.bin --out labels/
  # several devices one after another: add --count 10 (plug the next device in when asked)
  # no token at hand: --sql registrations.sql writes the SQL to run later in the Supabase SQL editor
  # try without hardware and without registering: --dry-run --out /tmp/labels
  # Seeed XIAO ESP32-C3 instead of the classic ESP32: --board xiao-c3 with dist/molaplan-ilp-xiao-c3-factory.bin
  # hardware variant B (on the indoor unit's connector), brand preset at the factory:
  #   … --variant wired --brand mitsubishi_cn105      (the buyer can change the brand in the app)

The account service URL/project is the Molaplan one; override with --project <ref>.
"""
import argparse
import base64
import hashlib
import json
import os
import secrets
import subprocess
import sys
import time
import urllib.request
from pathlib import Path

PROJECT = "fhuqbzdumxlqmgibhobl"
ALPHABET = "23456789ABCDEFGHJKLMNPQRSTUVWXYZ"  # no 0/O/1/I – the same as mp_new_code() in the database
CLAIM_URL = "https://molaplan.com/app/?claim="
MODELS = {"ilp": ("Molaplan ILP", "Ilmalämpöpumpun ohjain")}
# Boards (firmware env → release artifact molaplan-ilp-<board>[-factory].bin; the factory image is flashed at 0x0).
BOARDS = {
    "esp32": ("esp32", "ESP32 (WROOM-32)"),
    "xiao-c3": ("esp32c3", "Seeed XIAO ESP32-C3"),
}
VARIANTS = {"ir": "IR-ohjaus + oma lämpöanturi", "wired": "Johdotettu sisäyksikköön"}
# Wired drivers – the same ids as firmware/molaplan-ilp/lib/ilpcore/src/hp_wired.cpp kBrands.
WIRED_BRANDS = {
    "mitsubishi_cn105": "Mitsubishi Electric (CN105)",
    "panasonic_cnt": "Panasonic (CN-CNT)",
    "mhi_spi": "Mitsubishi Heavy (CNS)",
    "midea": "Midea ja rinnakkaismerkit",
    "daikin_s21": "Daikin (S21)",
    "toshiba": "Toshiba (CN22)",
    "gree": "Gree / Sinclair",
}


# ---------------------------------------------------------------- codes (unit-tested)
def new_device_id() -> str:
    return secrets.token_hex(8)


def new_secret() -> str:
    return base64.urlsafe_b64encode(secrets.token_bytes(32)).decode().rstrip("=")


def new_setup_code() -> str:
    return "".join(secrets.choice("0123456789") for _ in range(8))


def new_claim_code() -> str:
    return "".join(secrets.choice(ALPHABET) for _ in range(10))


def norm_code(code: str) -> str:
    return "".join(c for c in code.upper() if c.isalnum())


def pretty_claim(code: str) -> str:
    c = norm_code(code)
    return f"{c[:4]}-{c[4:8]}-{c[8:]}"


def sha256_hex(s: str) -> str:
    return hashlib.sha256(s.encode("utf-8")).hexdigest()


def ap_ssid(device_id: str) -> str:
    return "Molaplan-" + device_id[-4:].upper()


def register_sql(device_id: str, secret: str, claim: str, model: str) -> str:
    for v in (device_id, model):
        if not all(c.isalnum() or c in "_-" for c in v):
            raise ValueError("bad id/model")
    return (f"select public.mp_factory_register('{device_id}', '{sha256_hex(secret)}', "
            f"'{sha256_hex(norm_code(claim))}', '{model}');")


def provision_line(device_id: str, secret: str, setup: str, variant: str = "ir", brand: str = "") -> str:
    if variant not in VARIANTS:
        raise ValueError("variant")
    if variant == "wired" and brand and brand not in WIRED_BRANDS:
        raise ValueError("brand")
    d = {"id": device_id, "secret": secret, "setup": setup}
    if variant != "ir":
        d["variant"] = variant
    if brand:
        d["brand"] = brand
    return "MPPROV " + json.dumps(d, separators=(",", ":"))


def variant_text(variant: str, brand: str, board: str = "esp32") -> str:
    if variant == "wired":
        t = "Johdotettu: " + WIRED_BRANDS.get(brand, "merkki valitaan sovelluksessa")
    else:
        t = VARIANTS["ir"]
    return t if board == "esp32" else f"{t} · {BOARDS[board][1]}"


def check_image(image: str, board: str):
    """The factory image must belong to the chosen board (molaplan-ilp-<board>-factory.bin)."""
    name = os.path.basename(image)
    if name.startswith("molaplan-ilp-") and not name.startswith(f"molaplan-ilp-{board}-"):
        raise SystemExit(f"{name} is not the image of board '{board}' (expected molaplan-ilp-{board}-factory.bin)")


# ---------------------------------------------------------------- label
def make_label(out: Path, device_id: str, claim: str, setup: str, model: str, variant: str = "ir", brand: str = "",
               board: str = "esp32") -> list:
    import qrcode
    from PIL import Image, ImageDraw, ImageFont

    out.mkdir(parents=True, exist_ok=True)
    W, H = 1200, 600  # 60 × 30 mm at ~500 dpi
    img = Image.new("RGB", (W, H), "white")
    d = ImageDraw.Draw(img)
    qr = qrcode.QRCode(border=1, box_size=10, error_correction=qrcode.constants.ERROR_CORRECT_M)
    qr.add_data(CLAIM_URL + norm_code(claim))
    qr.make(fit=True)
    q = qr.make_image(fill_color="black", back_color="white").convert("RGB").resize((520, 520))
    img.paste(q, (40, 40))

    def font(size, bold=False):
        for f in (["DejaVuSans-Bold.ttf", "DejaVuSans.ttf"] if bold else ["DejaVuSans.ttf"]):
            for base in ("/usr/share/fonts/truetype/dejavu/", ""):
                try:
                    return ImageFont.truetype(base + f, size)
                except OSError:
                    pass
        return ImageFont.load_default()

    x = 600
    title, sub = MODELS.get(model, ("Molaplan", ""))
    d.text((x, 36), title, font=font(36, True), fill="black")
    d.text((x, 84), sub, font=font(24), fill="black")
    d.text((40, 562), variant_text(variant, brand, board), font=font(22), fill="black")
    d.text((x, 140), "Sovelluksessa: Lisää ostettu laite", font=font(24), fill="black")
    d.text((x, 205), "Lunastuskoodi", font=font(24), fill="black")
    d.text((x, 240), pretty_claim(claim), font=font(46, True), fill="black")
    d.text((x, 320), "Asetuskoodi (Wi-Fi ja PIN)", font=font(24), fill="black")
    d.text((x, 355), f"{setup[:4]} {setup[4:]}", font=font(46, True), fill="black")
    d.text((x, 435), f"Asetusverkko: {ap_ssid(device_id)}", font=font(26), fill="black")
    d.text((x, 480), f"Laite: {device_id}", font=font(22), fill="black")
    d.text((x, 530), "Lunastuskoodi toimii vain kerran.", font=font(20), fill="black")
    png = out / f"molaplan-{device_id}.png"
    pdf = out / f"molaplan-{device_id}.pdf"
    img.save(png)
    img.save(pdf, "PDF", resolution=508)
    return [png, pdf]


# ---------------------------------------------------------------- device (serial)
def flash(port: str, image: str, board: str = "esp32"):
    check_image(image, board)
    chip = BOARDS[board][0]  # the factory image is a merged image that starts at 0x0 (the C3 bootloader lives at 0x0)
    print(f"Flashing {image} ({chip}) …")
    subprocess.run([sys.executable, "-m", "esptool", "--chip", chip, "--port", port, "--baud", "460800",
                    "write_flash", "0x0", image], check=True)


def open_port(port: str, board: str, wait: float = 12.0):
    """The C3's USB port disappears and returns while it resets: retry opening it for a while."""
    import serial

    end = time.time() + (wait if board != "esp32" else 0)
    while True:
        try:
            return serial.Serial(port, 115200, timeout=0.5)
        except (serial.SerialException, OSError):
            if time.time() >= end:
                raise
            time.sleep(0.5)


def write_identity(port: str, line: str, device_id: str, timeout: float = 25.0, board: str = "esp32"):
    with open_port(port, board) as s:
        s.dtr = False
        s.rts = True
        time.sleep(0.1)
        s.rts = False  # reset into the application
        end = time.time() + timeout
        state = "wait"
        buf = b""
        last_info = 0.0
        while time.time() < end:
            if state == "wait" and time.time() - last_info > 1.5:
                s.write(b"MPINFO\n")
                last_info = time.time()
            buf += s.read(256)
            while b"\n" in buf:
                raw, buf = buf.split(b"\n", 1)
                text = raw.decode("utf-8", "replace").strip()
                if text.startswith("MPINFO ") and state == "wait":
                    info = json.loads(text[7:])
                    if info.get("board") and info["board"] != board:
                        raise SystemExit(f"the device runs the '{info['board']}' firmware, not '{board}' (--board)")
                    if info.get("provisioned"):
                        raise SystemExit(f"This device is already provisioned (id {info.get('id')}). "
                                         "Erase the flash (esptool erase_flash) only if it was never sold.")
                    s.write(line.encode() + b"\n")
                    state = "sent"
                elif text.startswith("MPPROV OK"):
                    if text.split()[-1] != device_id:
                        raise SystemExit("device answered with another id")
                    return
                elif text.startswith("MPPROV ERR"):
                    raise SystemExit("device refused: " + text[11:])
        raise SystemExit("no answer from the device (is the Molaplan ILP firmware on it?)")


# ---------------------------------------------------------------- account service
def register(sql: str, project: str):
    token = os.environ.get("MOLAPLAN_SUPABASE_TOKEN") or os.environ.get("SUPABASE_ACCESS_TOKEN")
    if not token:
        raise SystemExit("MOLAPLAN_SUPABASE_TOKEN is not set (or use --sql FILE)")
    req = urllib.request.Request(
        f"https://api.supabase.com/v1/projects/{project}/database/query",
        data=json.dumps({"query": sql}).encode(),
        headers={"Authorization": f"Bearer {token}", "Content-Type": "application/json",
                 "User-Agent": "molaplan-factory/1"},
        method="POST")
    with urllib.request.urlopen(req, timeout=30) as r:
        if r.status >= 300:
            raise SystemExit(f"registration failed: HTTP {r.status}")


def one(args, n: int):
    device_id, secret, setup, claim = new_device_id(), new_secret(), new_setup_code(), new_claim_code()
    if args.port and not args.dry_run:
        if args.count > 1 and n > 0:
            input(f"Device {n + 1}/{args.count}: plug it in and press Enter … ")
        if args.flash:
            flash(args.port, args.flash, args.board)
            time.sleep(1.0)
        write_identity(args.port, provision_line(device_id, secret, setup, args.variant, args.brand or ""), device_id,
                       board=args.board)
    sql = register_sql(device_id, secret, claim, args.model)
    if args.dry_run:
        pass
    elif args.sql:
        with open(args.sql, "a") as f:
            f.write(sql + "\n")
    else:
        register(sql, args.project)
    files = make_label(Path(args.out), device_id, claim, setup, args.model, args.variant, args.brand or "", args.board)
    log = Path(args.out) / "provisioned.csv"  # no secrets or codes here
    new = not log.exists()
    with open(log, "a") as f:
        if new:
            f.write("time,device_id,model,board,variant,brand,registered\n")
        f.write(f"{time.strftime('%Y-%m-%dT%H:%M:%S%z')},{device_id},{args.model},{args.board},{args.variant},{args.brand or ''},"
                f"{'dry-run' if args.dry_run else ('sql-file' if args.sql else 'yes')}\n")
    del secret  # never stored on this computer
    print(f"OK {device_id}: label {files[0].name} / {files[1].name}")


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--port", help="serial port of the device, e.g. /dev/ttyUSB0 or COM5")
    p.add_argument("--flash", help="factory image to flash first (molaplan-ilp-<board>-factory.bin)")
    p.add_argument("--model", default="ilp", choices=sorted(MODELS))
    p.add_argument("--board", default="esp32", choices=sorted(BOARDS),
                   help="esp32 = classic ESP32 (default), xiao-c3 = Seeed Studio XIAO ESP32-C3")
    p.add_argument("--variant", default="ir", choices=sorted(VARIANTS),
                   help="ir = IR + own sensor (A), wired = on the indoor unit's connector (B)")
    p.add_argument("--brand", choices=sorted(WIRED_BRANDS), help="wired: preset protocol driver")
    p.add_argument("--count", type=int, default=1)
    p.add_argument("--out", default="labels")
    p.add_argument("--sql", help="append the registration SQL to this file instead of registering now")
    p.add_argument("--project", default=PROJECT)
    p.add_argument("--dry-run", action="store_true", help="no device, no registration – only a sample label")
    a = p.parse_args()
    if not a.dry_run and not a.port:
        p.error("--port is required (or --dry-run)")
    if a.brand and a.variant != "wired":
        p.error("--brand needs --variant wired (an IR brand is chosen in the app)")
    for n in range(a.count):
        one(a, n)


if __name__ == "__main__":
    main()
