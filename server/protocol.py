"""Wire contract for terminal_pintar.ino. Never coerce booleans or strings to numbers."""

import json
import math
import re
from dataclasses import dataclass, field
from pathlib import Path


@dataclass(frozen=True)
class Broker:
    host: str
    device_id: str
    port: int = 1883
    username: str = field(default="", repr=False)
    password: str = field(default="", repr=False)
    tls: bool = False
    ca_file: str | None = None
    history_host: str | None = None

    def __post_init__(self):
        if (
            not isinstance(self.host, str)
            or not self.host.strip()
            or self.host == "BROKER_HOST"
            or not integer(self.port, 1, 65535)
            or type(self.tls) is not bool
            or (
                self.history_host is not None
                and (not isinstance(self.history_host, str) or not self.history_host.strip())
            )
            or (
                self.ca_file is not None
                and (not self.tls or not isinstance(self.ca_file, str) or not self.ca_file.strip())
            )
            or not isinstance(self.username, str)
            or not isinstance(self.password, str)
            or (self.password and not self.username)
        ):
            raise ValueError("Periksa alamat, port, TLS, dan akun broker.")
        if self.device_id == "ISI_ID_UNIK":
            raise ValueError("Ganti ID contoh dengan ID perangkat yang unik.")
        if not isinstance(self.device_id, str) or not re.fullmatch(
            r"[a-zA-Z0-9_.-]{1,48}", self.device_id
        ):
            raise ValueError("ID perangkat harus 1–48 karakter tanpa pemisah topik.")

    @property
    def prefix(self):
        return f"terminalpintar/{self.device_id}"

    @property
    def source(self):
        # Keep the same log when the same broker moves from a LAN IP to loopback.
        return json.dumps([(self.history_host or self.host).lower(), self.port, self.device_id])

    @classmethod
    def load(cls, path):
        path = Path(path)
        data = json.loads(path.read_text(encoding="utf-8-sig"))
        if isinstance(data.get("ca_file"), str) and data["ca_file"].strip():
            data["ca_file"] = str(path.parent / data["ca_file"])
        return cls(**data)


class ApiError(Exception):
    def __init__(self, message, status=400):
        super().__init__(message)
        self.status = status


def integer(value, low, high):
    return type(value) is int and low <= value <= high


def number(value, low=0, high=1e9):
    return value is None or (
        type(value) in (int, float) and low <= value <= high and math.isfinite(value)
    )


def four(values, valid):
    return isinstance(values, list) and len(values) == 4 and all(map(valid, values))


def bit(value):
    return integer(value, 0, 1)


def temperature(value):
    return number(value, -50, 125)


def config_ok(data):
    return (
        data.keys() - {"wifi"} == {"batas", "trip", "saklar", "prio", "mute"}
        and integer(data["batas"], 50, 2000)
        and integer(data["trip"], 40, 80)
        and four(data["saklar"], bit)
        and four(data["prio"], lambda v: integer(v, 1, 9))
        and bit(data["mute"])
    )


def wifi_config(data):
    if not isinstance(data, dict) or data.keys() - {"add"} != {"session", "current", "ssids"}:
        return None
    if "add" in data and data["add"] is not True:
        return None
    names = data["ssids"]
    if not (
        integer(data["session"], 1, 200_000_000)
        and isinstance(names, list) and 1 <= len(names) <= 8
        and integer(data["current"], 1, len(names))
        and all(isinstance(s, str) and re.fullmatch(r"(?:[0-9a-f]{2}){1,32}", s) for s in names)
    ):
        return None
    try:
        decoded = [bytes.fromhex(s).decode("utf-8") for s in names]
    except UnicodeDecodeError:
        return None
    if len(set(decoded)) != len(names) or not all(text(s, 32) for s in decoded):
        return None
    return {**data, "ssids": decoded}


def valid_network(body):
    if not isinstance(body, dict) or body.keys() != {"session", "ssid", "password"}:
        return False
    ssid, password = body["ssid"], body["password"]
    return (
        integer(body["session"], 1, 200_000_000)
        and text(ssid, 32) and len(ssid.encode("utf-8")) <= 32
        and isinstance(password, str) and 8 <= len(password) <= 63
        and password.isascii() and password.isprintable()
        and ssid != password
    )


MEASUREMENTS = {"v", "i", "p", "e", "f", "kwh_hari", "kwh_bulan"}
EVENT_CODES = {"overload", "overheat", "sensor_error", "pzem_error"}
TOPICS = ("status", "telemetri", "konfig", "event")
CONTROL_LIMITS = {"batas": (50, 2000), "trip": (40, 80), "mute": (0, 1)}
for index in range(1, 5):
    CONTROL_LIMITS[f"saklar/{index}"] = (0, 1)
    CONTROL_LIMITS[f"prio/{index}"] = (1, 9)


def reported(config, target):
    key, _, index = target.partition("/")
    return config[key][int(index) - 1] if index else config[key]


def text(value, size):
    return (
        isinstance(value, str)
        and 0 < len(value) <= size
        and value.isprintable()
        and bool(value.strip())
    )


def telemetry_ok(data):
    fields = MEASUREMENTS | {"pf", "t", "suhu", "hari", "hari_bulan", "alarm", "status", "relay"}
    return (
        data.keys() in (fields, fields | {"rssi"})
        and all(number(data[k]) for k in MEASUREMENTS)
        and number(data["pf"], 0, 1)
        and temperature(data["suhu"])
        and four(data["t"], temperature)
        and four(data["relay"], bit)
        and integer(data["alarm"], 0, 4)
        and text(data["status"], 96)
        and integer(data["hari_bulan"], 28, 31)
        and integer(data["hari"], 0, data["hari_bulan"])
        and (data.get("rssi") is None or integer(data["rssi"], -127, 0))
    )


def decode(suffix, payload, retained):
    if len(payload) > 768 or suffix not in TOPICS:
        return None
    if suffix == "status":
        return payload.decode() if payload in (b"online", b"offline") else None
    if retained and suffix != "konfig":
        return None
    try:
        data = json.loads(payload.decode("utf-8"))
    except (ValueError, RecursionError):
        return None
    if not isinstance(data, dict):
        return None
    if suffix == "telemetri":
        valid = telemetry_ok(data)
    elif suffix == "konfig":
        valid = config_ok(data)
        if valid and "wifi" in data:
            # Never forward raw extra fields or let a bad SSID disable electrical controls.
            wifi = wifi_config(data.pop("wifi"))
            if wifi:
                data["wifi"] = wifi
    else:
        valid = (
            data.keys() == {"kode", "teks"}
            and isinstance(data["kode"], str)
            and data["kode"] in EVENT_CODES
            and text(data["teks"], 95)
        )
    return data if valid else None
