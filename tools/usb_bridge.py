import argparse
import json
import urllib.error
import urllib.request
from pathlib import Path

import serial

ROOT = Path(__file__).resolve().parents[1]
PREFIX = b"IOT_SYNC "
MAX_FRAME = 16384


def sync_flask(frame, token, base_url):
    request = urllib.request.Request(
        f"{base_url}/api/device/sync",
        data=frame,
        headers={"Content-Type": "application/json", "Authorization": f"Bearer {token}"},
    )
    with urllib.request.urlopen(request, timeout=2) as response:
        body = response.read(MAX_FRAME)
    if len(body) == MAX_FRAME:
        raise ValueError("Respons Flask terlalu besar.")
    body = body.strip()
    if b"\n" in body or b"\r" in body:
        raise ValueError("Respons Flask harus satu baris.")
    return body


def bridge(port_name, token, base_url):
    port = serial.Serial(baudrate=115200, timeout=0.7, write_timeout=1,
                         rtscts=False, dsrdtr=False)
    port.port = port_name
    port.dtr = False
    port.rts = False
    with port:
        print(f"Menunggu paket demo USB di {port_name}.", flush=True)
        previous_status = ""
        buffer = b""
        discard = False
        while True:
            chunk = port.read_until(b"\n", size=MAX_FRAME)
            if not chunk:
                continue
            buffer += chunk
            if len(buffer) >= MAX_FRAME:
                discard = not buffer.endswith(b"\n")
                buffer = b""
                continue
            if not buffer.endswith(b"\n"):
                continue
            line, buffer = buffer.rstrip(b"\r\n"), b""
            if discard:
                discard = False
                continue
            # The ROM can leave diagnostic bytes on the port during boot.
            marker = line.find(PREFIX)
            if marker < 0:
                continue
            frame = line[marker + len(PREFIX):]
            try:
                telemetry = json.loads(frame)
                seq = telemetry.get("seq") if isinstance(telemetry, dict) else None
                if (type(seq) is not int or not 1 <= seq <= 2**32 - 1
                        or telemetry.get("simulated") is not True):
                    continue
            except (UnicodeError, ValueError):
                continue

            try:
                response = sync_flask(frame, token, base_url)
            except urllib.error.HTTPError as error:
                status = f"Flask menolak sinkronisasi dengan HTTP {error.code}."
            except (ValueError, urllib.error.URLError, TimeoutError):
                status = "Flask sedang tidak bisa dijangkau atau responsnya tidak valid."
            else:
                port.write(b"IOT_REPLY " + str(seq).encode("ascii") + b" " + response + b"\n")
                status = "ESP32 mode demo tersinkron ke Flask melalui USB."
            if status != previous_status:
                print(status, flush=True)
                previous_status = status


def main():
    parser = argparse.ArgumentParser(description="Jembatan USB untuk firmware ESP32 mode demo_usb")
    parser.add_argument("--port", required=True, help="Misalnya COM7")
    parser.add_argument("--server", default="http://127.0.0.1:8080")
    args = parser.parse_args()
    keys_file = ROOT / "server" / "data" / "demo-keys.json"
    token = json.loads(keys_file.read_text(encoding="utf-8-sig"))["device"]
    try:
        bridge(args.port, token, args.server.rstrip("/"))
    except serial.SerialException as error:
        parser.exit(1, f"Port serial tidak bisa dipakai: {error}\n")
    except KeyboardInterrupt:
        print("\nJembatan USB dihentikan.", flush=True)


if __name__ == "__main__":
    main()
