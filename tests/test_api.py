import json
import queue
import sqlite3
import tempfile
import unittest
from contextlib import closing
from pathlib import Path
from unittest.mock import Mock, patch

from mqtt_lab import CONFIG, MOSQUITTO, OPERATOR, Lab, telemetry, wifi

from server.app import create_app
from server.monitor import WriterBusy
from server.operator_token import read_token, write_token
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

    def test_outlet_history_preserves_missing_values_and_relay_changes(self):
        self.prepare()
        self.push("telemetri", telemetry(t=[None, 32, 33, 34], relay=[0, 1, 1, 0]))
        rows = self.client.get("/api/history?hours=1", headers=OPERATOR).get_json()["samples"]
        self.assertEqual([s["t"][2] for s in rows], [None, 33])
        self.assertEqual([s["relay"][2] for s in rows], [0, 1])
        self.assertIsNone(rows[1]["t"][0])

    def test_wifi_requires_current_list_auth_and_fresh_idle_device(self):
        self.prepare()
        body = {"session": 123, "slot": 2}

        def choose(**extra):
            return self.client.post("/api/wifi", json={**body, **extra}, headers=OPERATOR)

        self.assertEqual(self.client.post("/api/wifi", json=body).status_code, 401)
        self.assertEqual(choose().status_code, 409)
        self.assertEqual(self.command("wifi", 1232).status_code, 400)
        for invalid in [
            dict(wifi(), password="secret"), dict(wifi(), ssids=["00"]),
            dict(wifi(), ssids=["ff"]), dict(wifi(), current=3),
            dict(wifi(), ssids=["41"] * 9), dict(wifi(), session=True),
        ]:
            self.push("konfig", dict(CONFIG, wifi=invalid))
            self.assertEqual(self.monitor.snapshot()["konfig"], CONFIG)
        self.push("konfig", dict(CONFIG, wifi=wifi()), True)
        self.assertEqual(self.monitor.config["wifi"]["ssids"], ["Lab A", "Lab B"])
        for extra in [{"slot": False}, {"slot": 9}, {"slot": "1"}, {"password": "test"}]:
            self.assertEqual(choose(**extra).status_code, 400)
        for extra in [{"slot": 1}, {"slot": 3}, {"session": 124}]:
            self.assertEqual(choose(**extra).status_code, 409)
        self.now += 6
        self.assertEqual(choose().status_code, 409)
        self.publish.assert_not_called()
        self.push("telemetri", telemetry())
        self.command("mute", 1)
        self.assertEqual(choose().status_code, 409)
        self.publish.assert_called_once_with("mute", "1")

    def test_wifi_waits_for_new_live_session_and_telemetry_without_replay(self):
        self.prepare()
        self.push("konfig", dict(CONFIG, wifi=wifi()))
        change = {"session": 123, "slot": 2}
        self.assertEqual(self.client.post("/api/wifi", json=change, headers=OPERATOR).status_code, 202)
        self.assertFalse(self.monitor.snapshot()["ready"])
        self.assertEqual(self.command("mute", 1).status_code, 409)
        self.assertEqual(self.client.post("/api/wifi", json=change, headers=OPERATOR).status_code, 409)
        self.monitor.ingest("status", b"offline")
        self.now += 48
        self.monitor.ingest("status", b"online")
        for info, retained in [(wifi(124, 2), True), (wifi(123, 2), False)]:
            self.push("konfig", dict(CONFIG, wifi=info), retained)
            self.push("telemetri", telemetry())
            self.assertEqual(self.monitor.commands["wifi"]["status"], "pending")
        self.push("konfig", dict(CONFIG, wifi=wifi(124, 2)))
        self.assertEqual(self.monitor.commands["wifi"]["status"], "pending")
        self.push("telemetri", telemetry())
        self.assertEqual(self.monitor.commands["wifi"]["status"], "confirmed")
        self.assertTrue(self.monitor.snapshot()["ready"])
        self.publish.assert_called_once_with("wifi", "1232")

    def test_wifi_fallback_and_timeout(self):
        self.prepare()
        self.push("konfig", dict(CONFIG, wifi=wifi()))
        self.monitor.switch_wifi({"session": 123, "slot": 2}, self.publish)
        self.push("konfig", dict(CONFIG, wifi=wifi(124, 1)))
        self.push("telemetri", telemetry())
        self.assertEqual(self.monitor.commands["wifi"]["status"], "fallback")
        self.monitor.switch_wifi({"session": 124, "slot": 2}, self.publish)
        self.now += 101
        self.assertEqual(self.monitor.snapshot()["commands"]["wifi"]["status"], "timeout")
        self.assertEqual(self.publish.call_count, 2)

    def test_network_add_guards(self):
        self.prepare()
        bridge = self.app.extensions["mqtt"]
        body = {"session": 123, "ssid": "Lab C", "password": "example with spaces"}

        def add(**extra):
            return self.client.post("/api/wifi/networks", headers=OPERATOR, json={**body, **extra})

        self.assertEqual(self.client.post("/api/wifi/networks", json=body).status_code, 401)
        self.assertEqual(self.command("wifi_add", 1).status_code, 400)
        for host in ["localhost", "192.0.2.4"]:
            denied = self.client.post(
                "/api/wifi/networks", base_url=f"http://{host}:8080", json=body,
                headers={**OPERATOR, "X-Forwarded-Proto": "https", "X-Forwarded-For": "127.0.0.1"},
                environ_overrides={"REMOTE_ADDR": "192.0.2.5"},
            )
            self.assertEqual(denied.status_code, 403)
        self.assertEqual(add().status_code, 409)
        self.push("konfig", dict(CONFIG, wifi=wifi()))
        self.assertEqual(add().status_code, 409)
        capable = dict(wifi(), add=True)
        self.push("konfig", dict(CONFIG, wifi=capable))
        with patch.object(bridge.client, "publish") as publish:
            self.assertEqual(add().status_code, 503)  # No MQTT TLS in this fixture.
            publish.assert_not_called()
        bridge.provision = Mock()
        for extra in [
            {"ssid": ""}, {"ssid": "  "}, {"ssid": "é" * 17}, {"ssid": "A\nB"},
            {"password": ""}, {"password": "a" * 7}, {"password": "a" * 64},
            {"password": "example\n"}, {"password": ["abc"]}, {"session": False},
            {"slot": 1}, {"ssid": body["password"]},
        ]:
            self.assertEqual(add(**extra).status_code, 400)
        self.assertEqual(add(ssid="Lab B").status_code, 409)
        self.assertEqual(add(session=111).status_code, 409)
        full = dict(capable, ssids=[str(i).encode().hex() for i in range(8)])
        self.push("konfig", dict(CONFIG, wifi=full))
        self.assertEqual(add().status_code, 409)
        self.push("konfig", dict(CONFIG, wifi=capable))
        self.now += 6
        self.assertEqual(add().status_code, 409)
        self.push("telemetri", telemetry())
        self.command("mute", 1)
        self.assertEqual(add().status_code, 409)
        bridge.provision.assert_not_called()

    def test_network_add_private_packet_and_device_confirmation(self):
        self.prepare()
        bridge = self.app.extensions["mqtt"]
        bridge.config = Broker("localhost", "lab-a", username="test", password="test",
                                tls=True, ca_file="fixture.pem")
        info = dict(wifi(), add=True)
        self.push("konfig", dict(CONFIG, wifi=info))
        name, secret = "Ruang é", "  abc def  "
        body = {"session": 123, "ssid": name, "password": secret}
        with patch.object(bridge, "client") as client:
            client.publish.return_value = Mock(rc=0, mid=77)
            response = self.client.post(
                "/api/wifi/networks", headers=OPERATOR, json=body,
                base_url="https://192.0.2.4:8443", environ_overrides={"REMOTE_ADDR": "192.0.2.5"},
            )
            self.assertEqual(response.status_code, 202)
            self.assertNotIn(secret, response.get_data(as_text=True))
            self.assertFalse(self.monitor.snapshot()["ready"])
            self.assertEqual(self.command("mute", 1).status_code, 409)
            self.assertEqual(self.client.post(
                "/api/wifi/networks", json=body, headers=OPERATOR
            ).status_code, 409)
            client.publish.assert_called_once_with(
                bridge.config.prefix + "/provision/wifi",
                b"\x00\x00\x00\x7b\x08\x0b" + name.encode() + secret.encode(), qos=0, retain=False,
            )
        updated = dict(info, session=124, ssids=info["ssids"] + [name.encode().hex()])
        self.push("konfig", dict(CONFIG, wifi=updated))
        self.monitor.published(77)
        self.push("konfig", dict(CONFIG, wifi=updated), True)
        self.push("konfig", dict(CONFIG, wifi=info))
        self.assertEqual(self.monitor.commands["wifi_add"]["status"], "pending")
        self.push("konfig", dict(CONFIG, wifi=updated))
        self.assertEqual(self.monitor.commands["wifi_add"]["status"], "confirmed")
        self.assertTrue(self.monitor.snapshot()["ready"])
        self.assertNotIn(secret, repr(self.monitor.frames))
        self.assertNotIn(secret, next(self.monitor.stream()))
        self.monitor.history.tail.result(timeout=2)
        self.assertNotIn(secret.encode(), self.db.read_bytes())

    def test_network_add_never_resends_after_timeout_or_disconnect(self):
        self.prepare()
        body = {"session": 123, "ssid": "Lab C", "password": "sample-only"}
        self.push("konfig", dict(CONFIG, wifi=dict(wifi(), add=True)))
        self.monitor.add_wifi(body, self.publish)
        self.now += 11
        self.assertEqual(self.monitor.snapshot()["commands"]["wifi_add"]["status"], "timeout")
        self.push("telemetri", telemetry())
        self.monitor.add_wifi(body, self.publish)
        self.monitor.connection(False)
        self.monitor.connection(True)
        self.assertEqual(self.monitor.commands["wifi_add"]["status"], "interrupted")
        self.assertEqual(self.publish.call_count, 2)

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

    def test_single_writer_before_mqtt_connect_and_restart(self):
        first = self.monitor.history
        first.claim_writer()
        second = create_app(self.db, "lab-operator", Broker("localhost", "lab-a"))
        bridge = second.extensions["mqtt"]
        self.addCleanup(bridge.monitor.history.close)
        with patch.object(bridge, "client") as client:
            with self.assertRaises(WriterBusy):
                bridge.start()
            client.connect_async.assert_not_called()
            client.loop_start.assert_not_called()
            a = first.append("telemetri", 100, telemetry())
            b = first.append("telemetri", 100, telemetry())
            first.close()
            bridge.start()
            client.connect_async.assert_called_once()
            c = bridge.monitor.history.append("telemetri", 100, telemetry())
            rows = bridge.monitor.history.read(1, 100)["samples"]
            self.assertEqual([r["id"] for r in rows], [a["id"], b["id"], c["id"]])
            self.assertEqual(c["id"], a["id"] + 2)

    def test_rotate_file_token_revokes_api_and_open_stream(self):
        key = self.db.parent / "operator.txt"
        write_token(key)
        original = read_token(key)
        write_token(key)
        self.assertTrue(read_token(key) == original)
        app = create_app(self.db, broker=Broker("localhost", "lab-a"), operator_file=key)
        monitor = app.extensions["monitor"]
        self.addCleanup(monitor.history.close)
        client = app.test_client()
        old = {"Authorization": "Bearer " + original.decode()}
        self.assertEqual(client.get("/api/state", headers=old).status_code, 200)
        stream = client.get("/api/state/stream", headers=old, buffered=False)
        self.addCleanup(stream.close)
        frames = iter(stream.response)
        self.assertTrue(next(frames).startswith(b"data: "))
        write_token(key, rotate=True)
        monitor.connection(True)
        with self.assertRaises(StopIteration):
            next(frames)
        self.assertEqual(client.get("/api/state", headers=old).status_code, 401)
        self.assertEqual(client.post("/api/commands", headers=old, json={}).status_code, 401)
        new = {"Authorization": "Bearer " + read_token(key).decode()}
        self.assertEqual(client.get("/api/state", headers=new).status_code, 200)
        key.write_bytes(b"")
        self.assertEqual(client.get("/api/state", headers=new).status_code, 401)
        self.assertEqual(client.get("/api/state", headers={"Authorization": "Bearer "}).status_code, 401)
        key.unlink()
        self.assertEqual(client.get("/api/state", headers=new).status_code, 401)

    def test_failed_rotation_preserves_original_token(self):
        key = self.db.parent / "operator.txt"
        write_token(key)
        original = read_token(key)
        before = set(key.parent.iterdir())
        with patch.object(Path, "replace", side_effect=PermissionError), self.assertRaises(PermissionError):
            write_token(key, rotate=True)
        self.assertTrue(read_token(key) == original)
        self.assertEqual(set(key.parent.iterdir()), before)

    def test_only_new_matching_echo_after_send(self):
        self.prepare()
        self.assertEqual(self.command("prio/3", 7).status_code, 202)
        self.assertEqual(self.command("prio/3", 5).status_code, 409)
        self.publish.assert_called_once_with("prio/3", "7")
        changed = dict(CONFIG, prio=[1, 2, 7, 4])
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
