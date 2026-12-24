"""Loopback-only MQTT fixture. No application config, credentials or persistent DB."""

import json
import os
import queue
import secrets
import shutil
import socket
import subprocess
import tempfile
import threading
from pathlib import Path

import paho.mqtt.client as mqtt

from server.app import create_app
from server.protocol import Broker

OPERATOR = {"Authorization": "Bearer lab-operator"}
CONFIG = {"batas": 900, "trip": 55, "saklar": [1, 1, 1, 1], "prio": [1, 2, 3, 4], "mute": 0}
MOSQUITTO = os.getenv("MOSQUITTO_BIN") or shutil.which("mosquitto")


def wifi(session=123, current=1):
    return {
        "session": session,
        "current": current,
        "ssids": [s.encode().hex() for s in ("Lab A", "Lab B")],
    }


def telemetry(**overrides):
    return {
        "v": 233.1,
        "i": 0.52,
        "p": 118.0,
        "e": 12.345,
        "pf": 0.98,
        "f": 50.0,
        "suhu": 31.5,
        "t": [30.1, 31.5, None, 30.2],
        "kwh_bulan": 3.21,
        "kwh_hari": None,
        "hari": 17,
        "hari_bulan": 31,
        "alarm": 0,
        "status": "NORMAL",
        "relay": [1, 1, 0, 1],
        "rssi": -61,
        **overrides,
    }


class Lab:
    def __init__(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.directory = Path(self.tmp.name)
        with socket.socket() as sock:
            sock.bind(("127.0.0.1", 0))
            port = sock.getsockname()[1]
        self.config = Broker("127.0.0.1", "lab-" + secrets.token_hex(7), port)
        self.app = create_app(self.directory / "lab.db", "lab-operator", self.config)
        self.bridge = self.app.extensions["mqtt"]
        self.monitor = self.bridge.monitor
        self.commands = queue.Queue()
        self.subscribed = threading.Event()

    def _connect(self, client, *_):
        client.subscribe(self.config.prefix + "/set/#")

    def start_broker(self):
        self.device = mqtt.Client(mqtt.CallbackAPIVersion.VERSION2, client_id=self.config.device_id)
        self.device.on_connect = self._connect
        self.device.on_subscribe = lambda *_: self.subscribed.set()
        self.device.on_message = lambda _, __, msg: self.commands.put(
            (msg.topic, msg.payload.decode(), msg.retain)
        )
        path = self.directory / "mosquitto.conf"
        path.write_text(
            f"listener {self.config.port} 127.0.0.1\nallow_anonymous true\n"
            + ("user nobody\n" if hasattr(os, "getuid") and os.getuid() == 0 else "")
        )
        self.process = subprocess.Popen([MOSQUITTO, "-c", str(path)], stderr=subprocess.DEVNULL)
        self.subscribed.clear()
        self.device.connect_async(self.config.host, self.config.port)
        self.device.loop_start()
        if not self.subscribed.wait(5):
            raise RuntimeError(f"Broker lokal tidak siap: {self.process.poll()}")

    def stop_broker(self):
        self.device.disconnect()
        self.device.loop_stop()
        if self.process.poll() is None:
            self.process.terminate()
            self.process.wait(timeout=5)

    def send(self, topic, data, retain=False):
        payload = data if isinstance(data, str) else json.dumps(data)
        result = self.device.publish(f"{self.config.prefix}/{topic}", payload, qos=1, retain=retain)
        result.wait_for_publish(timeout=3)
        assert result.is_published()

    def bootstrap(self):
        self.send("status", "online", True)
        self.send("konfig", CONFIG, True)

    def wait(self, predicate, timeout=6):
        with self.monitor.changed:
            if not self.monitor.changed.wait_for(
                lambda: predicate(self.monitor.snapshot()), timeout
            ):
                raise AssertionError(self.monitor.snapshot())

    def __enter__(self):
        self.start_broker()
        self.bootstrap()
        self.bridge.start()
        self.wait(lambda s: s["status"] == "online" and s["konfig"] == CONFIG)
        return self

    def __exit__(self, *_):
        self.bridge.stop()
        self.monitor.history.close()
        self.stop_broker()
        self.tmp.cleanup()
