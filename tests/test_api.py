import json
import queue
import sqlite3
import tempfile
import unittest
from contextlib import closing
from pathlib import Path
from unittest.mock import Mock

from mqtt_lab import CONFIG, MOSQUITTO, OPERATOR, Lab, telemetry

from server.app import create_app
from server.protocol import Broker


class MonitorTest(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.db = Path(tmp.name) / "monitor.sqlite3"
        self.now = 100
        self.app = create_app(
            self.db, "lab-operator", Broker("localhost", "lab-a"), lambda: self.now
        )
        self.monitor = self.app.extensions["monitor"]
        self.addCleanup(self.monitor.history.close)
        self.client = self.app.test_client()
        self.publish = Mock(return_value=123)
        self.app.extensions["mqtt"].publish = self.publish
        self.monitor.connection(True)

    def command(self, target, value):
        return self.client.post(
            "/api/commands", headers=OPERATOR, json={"target": target, "value": value}
        )

    def push(self, topic, data, retained=False):
        return self.monitor.ingest(topic, json.dumps(data).encode(), retained)

    def prepare(self):
        self.monitor.ingest("status", b"online", True)
        self.push("konfig", CONFIG, True)
        self.push("telemetri", telemetry())

    def test_retained_and_freshness_gates(self):
        self.monitor.ingest("status", b"online", True)
        self.assertEqual(self.command("mute", 1).status_code, 409)
        self.push("telemetri", telemetry())
        self.assertEqual(self.command("mute", 1).status_code, 409)
        self.push("konfig", CONFIG, True)
        self.assertTrue(self.monitor.snapshot()["ready"])
        self.now += 6
        self.assertEqual(self.command("mute", 1).status_code, 409)
        self.monitor.ingest("status", b"offline", True)
        self.push("telemetri", telemetry())
        self.assertFalse(self.monitor.snapshot()["ready"])
        self.publish.assert_not_called()

    def test_device_reboots_and_placeholder(self):
        with self.assertRaises(ValueError):
            Broker("localhost", "ISI_ID_UNIK")
        self.prepare()
        self.command("mute", 1)
        self.monitor.ingest("status", b"offline")
        self.push("konfig", CONFIG, True)
        self.monitor.ingest("status", b"online")
        self.push("telemetri", telemetry(hari=0, hari_bulan=30, kwh_bulan=None))
        self.assertFalse(self.monitor.snapshot()["ready"])
        self.push("konfig", dict(CONFIG, mute=1))
        self.assertTrue(self.monitor.snapshot()["ready"])
        self.assertEqual(self.monitor.snapshot()["commands"]["mute"]["status"], "interrupted")

    def test_sse_is_independent_of_sqlite_writer(self):
        stream = self.monitor.stream()
        next(stream)
        with closing(sqlite3.connect(self.db)) as db:
            db.execute("BEGIN IMMEDIATE")
            self.push("telemetri", telemetry(p=111))
            self.push("telemetri", telemetry(p=222))
            for power in (111, 222):
                self.assertEqual(json.loads(next(stream)[6:])["telemetri"]["p"], power)
            self.assertFalse(self.monitor.history.tail.done())
            db.rollback()
        rows = self.client.get("/api/history", headers=OPERATOR).get_json()["samples"]
        self.assertEqual([r["p"] for r in rows], [111, 222])

    def test_only_new_matching_echo_after_send(self):
        self.prepare()
        self.assertEqual(self.command("prio/3", 7).status_code, 202)
        self.assertEqual(self.command("prio/3", 5).status_code, 409)
        self.publish.assert_called_once_with("prio/3", "7")
        changed = dict(CONFIG, prio=[4, 3, 7, 1])
        self.push("konfig", changed)
        self.monitor.published(123)
        self.push("konfig", changed, True)
        self.push("konfig", CONFIG)
        self.assertEqual(self.monitor.snapshot()["commands"]["prio/3"]["status"], "pending")
        self.push("konfig", changed)
        self.assertEqual(self.monitor.snapshot()["commands"]["prio/3"]["status"], "confirmed")
        self.command("mute", 1)
        self.monitor.published(123)
        self.now += 10
        self.push("konfig", dict(CONFIG, mute=1))
        self.assertEqual(self.monitor.snapshot()["commands"]["mute"]["status"], "timeout")

    def test_invalid_messages_and_unauthorized_requests(self):
        self.prepare()
        before = self.monitor.snapshot()
        for topic, payload in [
            ("telemetri", telemetry(t=[1, 2])),
            ("telemetri", telemetry(p=True)),
            ("telemetri", telemetry(e=float("nan"))),
            ("telemetri", telemetry(alarm=5)),
            ("telemetri", telemetry(relay=[1, 0, 1, 2])),
            ("telemetri", telemetry(rssi="1")),
            ("konfig", dict(CONFIG, saklar=[1, 2, 3, 4])),
            ("konfig", dict(CONFIG, trip=55.1)),
            ("event", {"kode": "other", "teks": "!"}),
            ("event", {"kode": [], "teks": ""}),
            ("other/telemetri", telemetry()),
        ]:
            self.assertFalse(self.push(topic, payload))
        self.assertFalse(self.push("telemetri", telemetry(), True))
        self.assertFalse(self.monitor.ingest("status", b"online\n"))
        self.assertFalse(self.monitor.ingest("konfig", b"\xff"))
        self.assertFalse(self.monitor.ingest("event", b"{"))
        self.assertEqual(self.monitor.snapshot(), before)
        for key, value in [
            ("sim", 100),
            ("batas", 49),
            ("batas", 2001),
            ("trip", 55.5),
            ("trip", 81),
            ("saklar/0", 1),
            ("saklar/5", 0),
            ("mute", True),
            ("prio/1", "7"),
            ("prio/4", 10),
            ("#", 1),
            ("saklar/1", 2),
        ]:
            self.assertEqual(self.command(key, value).status_code, 400)
        self.publish.assert_not_called()
        for path in ["state", "state/stream", "history"]:
            self.assertEqual(self.client.get("/api/" + path).status_code, 401)
        self.assertEqual(self.client.post("/api/commands", json={}).status_code, 401)

    def test_stream_preserves_burst_null_events_and_snapshots(self):
        self.prepare()
        stream = self.client.get("/api/state/stream", headers=OPERATOR, buffered=False)
        self.addCleanup(stream.close)
        frames = iter(stream.response)

        def read():
            return json.loads(next(frames).removeprefix(b"data: "))

        first = read()
        self.assertEqual(first["konfig"]["saklar"][2], 1)
        self.assertEqual(first["telemetri"]["relay"][2], 0)
        for value in [111, 222, None, 0]:
            self.push("telemetri", telemetry(p=value))
        self.push("event", {"kode": "overheat", "teks": "Suhu tinggi"})
        for value in [111, 222, None, 0]:
            self.assertEqual(read()["telemetri"]["p"], value)
        self.assertEqual(read()["event"]["kode"], "overheat")
        self.now += 6
        self.assertFalse(read()["fresh"])
        data = self.client.get("/api/history", headers=OPERATOR).get_json()
        self.assertEqual([row["p"] for row in data["samples"]], [118, 111, 222, None, 0])
        self.assertEqual(len(data["events"]), 1)

    def test_source_isolation_and_restart(self):
        self.prepare()
        self.push("event", {"kode": "pzem_error", "teks": "PZEM"})
        self.monitor.history.close()
        with closing(sqlite3.connect(self.db)) as db, db:
            db.execute("CREATE TABLE samples(metrics TEXT)")
            db.execute("INSERT INTO samples VALUES ('legacy')")
        for cfg in [Broker("localhost", "lab-b"), Broker("127.0.0.1", "lab-a")]:
            app = create_app(self.db, "lab-operator", cfg)
            self.assertIsNone(app.extensions["monitor"].snapshot()["telemetri"])
            data = app.test_client().get("/api/history", headers=OPERATOR).get_json()
            self.assertEqual(data, {"events": [], "samples": []})
        restarted = create_app(self.db, "lab-operator", Broker("localhost", "lab-a"))
        state = restarted.extensions["monitor"].snapshot()
        self.assertFalse(state["ready"])
        self.assertEqual(state["telemetri"]["p"], 118)
        with closing(sqlite3.connect(self.db)) as db:
            self.assertEqual(db.execute("SELECT * FROM samples").fetchall(), [("legacy",)])


@unittest.skipUnless(MOSQUITTO, "Mosquitto lokal diperlukan")
class BrokerTest(unittest.TestCase):
    def test_real_broker_topics_disconnect_and_resubscribe(self):
        with Lab() as lab:
            client = lab.app.test_client()

            def send(key, value):
                return client.post(
                    "/api/commands", headers=OPERATOR, json={"target": key, "value": value}
                )

            self.assertFalse(lab.monitor.snapshot()["ready"])
            lab.send("telemetri", telemetry())
            lab.wait(lambda s: s["ready"])
            lab.send(
                "event",
                {"kode": "sensor_error", "teks": "Sensor suhu 3 tidak terbaca. Periksa kabel."},
            )
            lab.wait(lambda s: s["event"] is not None)
            config = json.loads(json.dumps(CONFIG))
            controls = {"batas": 50, "trip": 80, "mute": 1}
            for n in range(1, 5):
                controls[f"prio/{n}"] = n + 4
                controls[f"saklar/{n}"] = 0
            for key, value in controls.items():
                self.assertEqual(send(key, value).status_code, 202)
                self.assertEqual(
                    lab.commands.get(timeout=2),
                    (lab.config.prefix + "/set/" + key, str(value), False),
                )
                name, _, index = key.partition("/")
                if index:
                    config[name][int(index) - 1] = value
                else:
                    config[name] = value
                lab.send("konfig", config, True)
                lab.wait(lambda s, key=key: s["commands"][key]["status"] == "confirmed")
            # Subscribing again would replay any mistakenly retained commands.
            lab.subscribed.clear()
            lab.device.subscribe(lab.config.prefix + "/set/#")
            self.assertTrue(lab.subscribed.wait(2))
            with self.assertRaises(queue.Empty):
                lab.commands.get(timeout=0.2)
            self.assertEqual(send("batas", 2000).status_code, 202)
            lab.commands.get(timeout=2)
            lab.stop_broker()
            lab.wait(lambda s: not s["broker"])
            self.assertEqual(send("mute", 0).status_code, 409)
            lab.start_broker()
            lab.bootstrap()
            lab.wait(lambda s: s["broker"] and s["konfig"] == CONFIG)
            self.assertFalse(lab.monitor.snapshot()["ready"])
            lab.send("telemetri", telemetry(p=222))
            lab.wait(lambda s: s["ready"] and s["telemetri"]["p"] == 222)
            self.assertEqual(lab.monitor.snapshot()["commands"]["batas"]["status"], "interrupted")
            self.assertTrue(lab.commands.empty())
            lab.send("status", "offline", True)
            lab.wait(lambda s: not s["ready"])
