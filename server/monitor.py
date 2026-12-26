import json
import logging
import sqlite3
import time
from collections import deque
from concurrent.futures import ThreadPoolExecutor, TimeoutError
from contextlib import closing
from datetime import datetime, timezone
from pathlib import Path
from threading import BoundedSemaphore, Condition

from .billing import Billing, estimate, wh
from .protocol import CONTROL_LIMITS, ApiError, decode, integer, reported, valid_network

FRESH_SECONDS = 6
CONFIRM_SECONDS = 10
WIFI_SECONDS = 100
HEARTBEAT = 3
logger = logging.getLogger(__name__)


class WriterBusy(RuntimeError):
    """Another MQTT bridge already owns this database."""


def stamp(seconds):
    return datetime.fromtimestamp(seconds, timezone.utc).isoformat()


class History:
    """One append-only MQTT log. No reads or writes to legacy HTTP tables."""

    def __init__(self, path, source):
        self.path = Path(path).resolve()
        self.path.parent.mkdir(parents=True, exist_ok=True)
        self.source = source
        with closing(sqlite3.connect(self.path)) as db:
            db.executescript("""
                PRAGMA journal_mode=WAL;
                CREATE TABLE IF NOT EXISTS mqtt_log (
                    id INTEGER PRIMARY KEY, source TEXT NOT NULL, kind TEXT NOT NULL,
                    received REAL NOT NULL, body TEXT NOT NULL
                );
                CREATE INDEX IF NOT EXISTS mqtt_time ON mqtt_log(source, kind, received);
                CREATE TABLE IF NOT EXISTS energy_meter (
                    source TEXT PRIMARY KEY, last_wh INTEGER NOT NULL, reset_id INTEGER NOT NULL
                );
            """)
            self.last_id = db.execute("SELECT coalesce(max(id),0) FROM mqtt_log").fetchone()[0]
            self.last_wh, self.reset_id = db.execute(
                "SELECT last_wh,reset_id FROM energy_meter WHERE source=?", (source,)
            ).fetchone() or (None, 0)
        self.writer = ThreadPoolExecutor(max_workers=1, thread_name_prefix="mqtt-log")
        self.slots = BoundedSemaphore(2048)
        self.tail = None
        self._lease = None

    def claim_writer(self):
        # Keep a write reservation on a separate file, never on the live history.
        # SQLite releases the OS lock even when the process exits unexpectedly.
        lease = sqlite3.connect(str(self.path) + ".writer", timeout=0)
        try:
            lease.execute("BEGIN IMMEDIATE")
            with closing(sqlite3.connect(self.path)) as db:
                self.last_id = db.execute("SELECT coalesce(max(id),0) FROM mqtt_log").fetchone()[0]
        except sqlite3.Error as exc:
            lease.close()
            if getattr(exc, "sqlite_errorcode", None) == 5 or str(exc) == "database is locked":
                raise WriterBusy(
                    "Riwayat sedang dipakai server lain. Gunakan dashboard yang sudah aktif."
                ) from exc
            raise
        self._lease = lease

    def append(self, kind, received, body):
        # One bridge per DB. Reserve the same sortable id for SSE and HTTP before I/O.
        self.last_id = max(self.last_id + 1, int(received * 1_000_000))
        if kind == "telemetri" and body["e"] is not None and body["alarm"] != 1:
            current = wh(body["e"])
            if self.last_wh is not None and current < self.last_wh:
                self.reset_id = self.last_id
            self.last_wh = current
        if self.slots.acquire(blocking=False):
            self.tail = self.writer.submit(
                self._store, self.last_id, kind, received, body, self.last_wh, self.reset_id
            )
        else:
            logger.error("Antrean SQLite penuh. Sampel %s tidak tersimpan.", self.last_id)
        return {"id": self.last_id, "at": stamp(received), **body}

    def _store(self, row_id, kind, received, body, last_wh, reset_id):
        try:
            with closing(sqlite3.connect(self.path)) as db, db:
                db.execute(
                    "INSERT INTO mqtt_log(id,source,kind,received,body) VALUES (?,?,?,?,?)",
                    (row_id, self.source, kind, received, json.dumps(body)),
                )
                if kind == "telemetri" and last_wh is not None:
                    db.execute(
                        "INSERT INTO energy_meter VALUES (?,?,?) ON CONFLICT(source) DO UPDATE "
                        "SET last_wh=excluded.last_wh, reset_id=excluded.reset_id "
                        "WHERE last_wh!=excluded.last_wh OR reset_id!=excluded.reset_id",
                        (self.source, last_wh, reset_id),
                    )
        except sqlite3.Error:
            logger.exception("Gagal menyimpan riwayat %s.", row_id)
        finally:
            self.slots.release()

    def close(self):
        self.writer.shutdown(wait=True)
        if self._lease is not None:
            self._lease.close()
            self._lease = None

    def latest(self, kind):
        with closing(sqlite3.connect(self.path)) as db:
            row = db.execute(
                """SELECT id,received,body FROM mqtt_log WHERE source=? AND kind=?
                                ORDER BY received DESC,id DESC LIMIT 1""",
                (self.source, kind),
            ).fetchone()
            if row:
                return {"id": row[0], "at": stamp(row[1]), **json.loads(row[2])}

    def read(self, hours, now):
        # Only the history request may wait for prior writes, never MQTT or SSE.
        tail = self.tail
        if tail is not None:
            try:
                tail.result(timeout=2)
            except TimeoutError:
                raise ApiError("Riwayat masih diproses. Coba lagi.", 503) from None
        since = now - hours * 3600
        with closing(sqlite3.connect(self.path)) as db:
            db.execute("BEGIN")
            rows = db.execute(
                """
                SELECT id,received,json_extract(body,'$.p'),json_extract(body,'$.e'),
                       json_extract(body,'$.t'),json_extract(body,'$.relay')
                FROM mqtt_log WHERE source=? AND kind='telemetri' AND received>=?
                ORDER BY received,id
            """,
                (self.source, since),
            )
            samples = [
                {"id": i, "at": stamp(at), "p": p, "e": e,
                 "t": json.loads(t) if t else [None] * 4,
                 "relay": json.loads(relay) if relay else [None] * 4}
                for i, at, p, e, t, relay in rows
            ]
            rows = db.execute(
                """
                SELECT id,received,body FROM mqtt_log WHERE source=? AND kind='event' AND received>=?
                ORDER BY received DESC,id DESC LIMIT 100
            """,
                (self.source, since),
            )
            events = [{"id": i, "at": stamp(at), **json.loads(body)} for i, at, body in rows]
        return {"samples": samples, "events": events}


class Monitor:
    def __init__(self, history, clock=time.monotonic):
        self.history = history
        self.billing = Billing(history)
        self.clock = clock
        self.changed = Condition()
        self.broker = False
        self.status = None
        self.config = None
        self.live_config = False
        self.sample = history.latest("telemetri")
        self.event = history.latest("event")
        self.fresh_until = None  # A persisted sample never authorizes control.
        self.commands = {}
        self.deadlines = {}
        self.inflight = {}
        self.version = 0
        self.frames = deque(maxlen=128)

    @property
    def ready(self):
        return (
            self.broker
            and self.status == "online"
            and self.config is not None
            and self.fresh_until is not None
            and "wifi" not in self.deadlines
            and "wifi_add" not in self.deadlines
        )

    def _snapshot(self):
        age = None
        if self.sample:
            age = max(0, int(time.time() - datetime.fromisoformat(self.sample["at"]).timestamp()))
        live = self.broker and self.status == "online" and self.fresh_until is not None
        return {
            "billing": estimate(self.billing.config, self.billing.latest,
                                self.sample if live else None, self.history.reset_id),
            "broker": self.broker,
            "status": self.status,
            "ready": self.ready,
            "fresh": self.fresh_until is not None,
            "age_seconds": age,
            "konfig": self.config,
            "telemetri": self.sample,
            "event": self.event,
            "commands": {k: v.copy() for k, v in self.commands.items()},
        }

    def _notify(self):
        self.version += 1
        self.frames.append((self.version, self._snapshot()))
        self.changed.notify_all()

    def _finish(self, target, status):
        self.commands[target]["status"] = status
        del self.deadlines[target]
        self.inflight.pop(target, None)

    def _lost(self):
        self.fresh_until = None
        self.live_config = False
        for target in list(self.deadlines):
            # A Wi-Fi switch intentionally closes MQTT. Await a new session, never resend.
            if target != "wifi":
                self._finish(target, "interrupted")

    def connection(self, connected):
        with self.changed:
            self._lost()
            self.broker = connected
            self.status = self.config = None
            self._notify()

    def _expire(self):
        now = self.clock()
        dirty = False
        if self.fresh_until is not None and now >= self.fresh_until:
            self.fresh_until = None
            dirty = True
        for key, deadline in list(self.deadlines.items()):
            if now >= deadline:
                self._finish(key, "timeout")
                dirty = True
        if dirty:
            self._notify()

    def snapshot(self):
        with self.changed:
            self._expire()
            return self._snapshot()

    def ingest(self, suffix, payload, retained=False):
        received = time.time()
        arrived = self.clock()
        data = decode(suffix, payload, retained)
        if data is None:
            return False
        with self.changed:
            if not self.broker:
                return False
            self._expire()
            if suffix == "status":
                if data == "offline" or (data == "online" and not retained):
                    # A new device session needs its own config and measurement.
                    self._lost()
                    self.config = None
                self.status = data
            elif suffix == "telemetri":
                self.sample = self.history.append(suffix, received, data)
                if self.status != "offline":
                    self.fresh_until = arrived + FRESH_SECONDS
                    if "wifi" in self.deadlines and self.live_config and self.status == "online":
                        wifi = (self.config or {}).get("wifi")
                        change = self.commands["wifi"]
                        if wifi and wifi["session"] != change["session"]:
                            current = wifi["ssids"][wifi["current"] - 1]
                            self._finish("wifi", "confirmed" if current == change["ssid"] else "fallback")
            elif suffix == "event":
                self.event = self.history.append(suffix, received, data)
            else:
                self.config = data
                self.live_config = not retained
                # The live echo of a retained publication has RETAIN=0. Replayed
                # retained snapshots establish state but never acknowledge writes.
                if not retained:
                    for target in list(self.deadlines):
                        if target == "wifi" or target in self.inflight:
                            continue
                        if target == "wifi_add":
                            change = self.commands[target]
                            wifi = data.get("wifi")
                            if wifi and wifi["session"] != change["session"]:
                                saved = change["ssid"] in wifi["ssids"]
                                self._finish(target, "confirmed" if saved else "interrupted")
                            continue
                        value = self.commands[target]["value"]
                        if reported(data, target) == value:
                            self._finish(target, "confirmed")
            self._notify()
            return True

    def add_wifi(self, body, provision):
        if not valid_network(body):
            raise ApiError("Periksa nama Wi-Fi (1–32 byte) dan sandi (8–63 karakter ASCII).")
        with self.changed:
            self._expire()
            if not self.ready or self.deadlines:
                raise ApiError("Tunggu ESP32 online dan perintah lain selesai.", 409)
            wifi = self.config.get("wifi")
            if not wifi or not wifi.get("add"):
                raise ApiError("Firmware ESP32 belum mendukung penambahan jaringan.", 409)
            session, ssid = body["session"], body["ssid"]
            if session != wifi["session"]:
                raise ApiError("Daftar Wi-Fi berubah. Buka ulang formulir.", 409)
            if ssid in wifi["ssids"]:
                raise ApiError("Nama Wi-Fi sudah tersimpan.", 409)
            if len(wifi["ssids"]) >= 8:
                raise ApiError("Daftar Wi-Fi penuh. Hapus jaringan lewat USB.", 409)
            # Only the public fields may enter command state, SSE frames or responses.
            self.inflight["wifi_add"] = provision(session, ssid, body["password"])
            self.deadlines["wifi_add"] = self.clock() + CONFIRM_SECONDS
            change = {"session": session, "ssid": ssid, "status": "pending"}
            self.commands["wifi_add"] = change
            self._notify()
            return change.copy()

    def switch_wifi(self, body, publish):
        if not (
            isinstance(body, dict) and body.keys() == {"slot", "session"}
            and integer(body["slot"], 1, 8) and integer(body["session"], 1, 200_000_000)
        ):
            raise ApiError("Pilih jaringan tersimpan dari daftar ESP32.")
        with self.changed:
            self._expire()
            if not self.ready or self.deadlines:
                raise ApiError("Tunggu perangkat online dan perintah lain selesai.", 409)
            wifi = self.config.get("wifi")
            slot = body["slot"]
            if not wifi or body["session"] != wifi["session"] or slot > len(wifi["ssids"]):
                raise ApiError("Daftar Wi-Fi berubah. Pilih ulang jaringan.", 409)
            if slot == wifi["current"]:
                raise ApiError("Jaringan sudah aktif.", 409)
            publish("wifi", str(wifi["session"] * 10 + slot))
            self.deadlines["wifi"] = self.clock() + WIFI_SECONDS
            self.commands["wifi"] = {
                "session": wifi["session"], "ssid": wifi["ssids"][slot - 1],
                "value": slot, "status": "pending",
            }
            self._notify()
            return self.commands["wifi"].copy()

    def command(self, body, publish):
        if not isinstance(body, dict) or body.keys() != {"target", "value"}:
            raise ApiError("Kirim target dan nilai.")
        key, value = body["target"], body["value"]
        if not isinstance(key, str) or key not in CONTROL_LIMITS:
            raise ApiError("Target tidak didukung.")
        if not integer(value, *CONTROL_LIMITS[key]):
            raise ApiError("Gunakan bilangan bulat dalam rentang yang diizinkan.")
        with self.changed:
            self._expire()
            if not self.ready:
                raise ApiError("Perangkat belum siap. Tunggu data terbaru.", 409)
            if key in self.deadlines:
                raise ApiError("Target masih menunggu konfirmasi.", 409)
            mid = publish(key, str(value))
            self.inflight[key] = mid
            self.deadlines[key] = self.clock() + CONFIRM_SECONDS
            self.commands[key] = {"value": value, "status": "pending"}
            self._notify()
            return self.commands[key].copy()

    def published(self, mid):
        # QoS 0: on_publish only indicates that Paho sent the packet.
        with self.changed:
            for key, pending in self.inflight.items():
                if pending == mid:
                    del self.inflight[key]
                    break

    def stream(self):
        with self.changed:
            self._expire()
            seen, first = self.version, self._snapshot()
        yield "data: " + json.dumps(first) + "\n\n"
        while True:
            with self.changed:
                self._expire()
                if seen == self.version:
                    deadlines = list(self.deadlines.values())
                    if self.fresh_until is not None:
                        deadlines.append(self.fresh_until)
                    wait = min([HEARTBEAT] + [d - self.clock() for d in deadlines])
                    self.changed.wait(timeout=max(0, wait))
                    self._expire()
                # Preserve bursts instead of collapsing two publications into one.
                frames = [frame for version, frame in self.frames if version > seen]
                if self.version - seen > self.frames.maxlen:
                    frames = [self._snapshot()]  # slow viewer: resync to latest
                seen = self.version
            if not frames:
                yield ": keepalive\n\n"
            for frame in frames:
                yield "data: " + json.dumps(frame) + "\n\n"
