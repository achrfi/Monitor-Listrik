import json
import tempfile
import unittest
from pathlib import Path
from unittest.mock import Mock

from web.app import create_app
from web.protocol import Broker
from web.tests.mqtt_lab import CONFIG, OPERATOR, telemetry


class BillingTest(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.db = Path(directory.name) / "billing.db"
        self.now = 10
        self.open()

    def open(self, name="terminal"):
        app = create_app(self.db, "lab-operator", Broker("localhost", name), lambda: self.now)
        self.monitor = app.extensions["monitor"]
        self.addCleanup(self.monitor.history.close)
        self.client = app.test_client()
        publish = app.extensions["mqtt"].publish = Mock()
        self.addCleanup(publish.assert_not_called)
        self.monitor.connection(True)
        self.monitor.ingest("status", b"online")
        self.monitor.ingest("konfig", json.dumps(CONFIG).encode(), True)

    def sample(self, **updates):
        packet = telemetry(e=100, kwh_hari=1.5, kwh_bulan=31.5, hari=11, hari_bulan=30)
        packet.update(updates)
        self.assertTrue(self.monitor.ingest("telemetri", json.dumps(packet).encode()))
        return self.state()

    def state(self):
        return self.client.get("/api/state", headers=OPERATOR).get_json()["billing"]

    def configure(self, mode="postpaid", rate=150000, budget=100000):
        response = self.client.post("/api/billing", headers=OPERATOR, json={
            "mode": mode, "rate_cents": rate, "budget": budget, "revision": self.state()["revision"]
        })
        self.assertEqual(response.status_code, 200)

    def buy(self, amount=100000, wh=65000, revision=None):
        return self.client.post("/api/billing/purchases", headers=OPERATOR, json={
            "amount": amount, "wh": wh,
            "revision": self.state()["revision"] if revision is None else revision,
        }).status_code

    def purchases(self):
        return self.client.get("/api/billing/purchases", headers=OPERATOR).get_json()["purchases"]

    def test_postpaid_and_budget(self):
        self.assertIsNone(self.sample()["month"])
        stream = self.monitor.stream()
        next(stream)
        self.configure()
        event = json.loads(next(stream)[6:])["billing"]
        self.assertEqual((event["today"], event["month"]), (2250, 47250))
        self.assertEqual((event["forecast_wh"], event["forecast"]), (90000, 135000))
        self.assertEqual(event["alert"], "forecast")
        self.assertEqual(self.sample(kwh_bulan=60)["alert"], "near")
        self.assertEqual(self.sample(kwh_bulan=70)["alert"], "limit")
        self.configure(rate=144470, budget=None)
        self.assertEqual(self.sample(kwh_hari=10)["today"], 14447)
        self.assertIsNone(self.state()["alert"])
        self.assertEqual(self.buy(), 409)

    def test_prepaid_multiple_purchases_and_restart(self):
        self.configure("prepaid", rate=None)
        self.assertIsNone(self.sample()["month"])
        self.assertEqual(self.buy(), 201)
        self.assertEqual(self.buy(revision=1), 409)
        b = self.sample(e=115)
        self.assertEqual((b["used_wh"], b["used_cost"], b["percent"]), (15000, 23077, 23.1))
        self.assertEqual((b["month"], b["forecast"]), (48462, 138462))
        self.assertEqual(self.sample(e=166)["percent"], 101.5)
        self.assertEqual(self.buy(30000, 20000), 201)
        self.assertEqual(self.state()["used_wh"], 0)
        self.assertEqual([p["amount"] for p in self.purchases()], [30000, 100000])
        self.monitor.history.close()
        self.open()
        self.assertIsNone(self.state()["used_cost"])
        self.assertEqual(self.sample(e=167)["used_cost"], 1500)
        self.configure()
        self.assertIsNone(self.state()["purchase"])
        self.assertEqual(len(self.purchases()), 2)
        self.monitor.history.close()
        self.open("other")
        self.assertEqual(self.purchases(), [])
        self.assertIsNone(self.state()["rate_cents"])

    def test_invalid_missing_stale_and_reset(self):
        self.configure("prepaid")
        self.assertEqual(self.buy(), 409)
        self.sample(e=None)
        self.assertEqual(self.buy(), 409)
        self.sample()
        self.assertEqual(self.buy(), 201)
        self.now += 6
        self.assertIsNone(self.state()["month"])
        self.assertEqual(self.buy(), 409)
        self.assertIsNone(self.sample(alarm=1)["alert"])
        self.assertIsNone(self.sample(e=None)["used_wh"])
        self.assertTrue(self.sample(e=0)["reset"])
        self.monitor.history.close()
        self.open()
        self.assertIsNone(self.sample(e=101)["used_cost"])
        self.assertEqual(self.buy(), 201)
        self.assertEqual(self.sample(e=102)["used_wh"], 1000)

    def test_early_month_and_zero(self):
        self.configure()
        for change in ({"hari": 3}, {"kwh_hari": None}, {"kwh_bulan": None}, {"kwh_bulan": .2}):
            self.assertIsNone(self.sample(**change)["forecast"])
        b = self.sample(kwh_bulan=0, kwh_hari=0)
        self.assertEqual((b["today"], b["month"], b["forecast"]), (0, 0, 0))
        self.assertEqual(self.sample(kwh_bulan=10, kwh_hari=10)["forecast"], 15000)
        self.assertEqual(self.sample(kwh_bulan=35, kwh_hari=5)["forecast_wh"], 92000)
        self.assertEqual(self.sample(hari_bulan=28)["forecast_wh"], 84000)

    def test_exact_thresholds_and_month_rollover(self):
        self.configure(rate=100000, budget=10000)
        self.assertIsNone(self.sample(hari=2, kwh_bulan=8.999)["alert"])
        self.assertEqual(self.sample(hari=2, kwh_bulan=9)["alert"], "near")
        self.assertEqual(self.sample(hari=2, kwh_bulan=10)["alert"], "limit")
        self.configure("prepaid")
        self.assertEqual(self.buy(30000, 20000), 201)
        b = self.sample(hari=1, e=103, kwh_bulan=.2, kwh_hari=.2)
        self.assertEqual((b["used_cost"], b["month"], b["percent"]), (4500, 300, 15))
        self.assertIsNone(b["forecast"])
        self.assertIsNone(b["alert"])

    def test_duplicate_purchase_from_two_operators(self):
        self.configure("prepaid")
        self.sample()
        revision = self.state()["revision"]
        self.assertEqual(self.buy(revision=revision), 201)
        self.assertEqual(self.buy(50000, 30000, revision), 409)
        self.assertEqual(len(self.purchases()), 1)
        self.assertEqual(self.state()["purchase"]["amount"], 100000)

    def test_auth_and_validation(self):
        for path in ("/api/billing", "/api/billing/purchases"):
            self.assertEqual(self.client.post(path, json={}).status_code, 401)
        self.assertEqual(self.client.get("/api/billing/purchases").status_code, 401)
        base = {"mode": "postpaid", "rate_cents": 150000, "budget": None, "revision": 0}
        for change in ({"rate_cents": None}, {"mode": "other"}, {"budget": True},
                       {"budget": 0}, {"rate_cents": 0}, {"secret": "extra"}):
            response = self.client.post("/api/billing", headers=OPERATOR, json={**base, **change})
            self.assertEqual(response.status_code, 400)
        self.configure("prepaid")
        self.sample()
        for amount, energy in ((0, 1000), (1, -1), (1, True), (1, 2.2), (10**20, 1)):
            self.assertEqual(self.buy(amount, energy), 400)
        self.assertEqual(self.purchases(), [])
