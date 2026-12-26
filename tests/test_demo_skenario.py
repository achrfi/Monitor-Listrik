import os
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

from mqtt_lab import MOSQUITTO, OPERATOR, Lab, telemetry

from tools.demo_skenario import (
    COST_STEPS,
    MONTH_START,
    KeepAlive,
    billing_step,
    separate_demo_avd,
    start_billing,
)


class DemoProfileTest(unittest.TestCase):
    def test_separate_profile_copies_only_configuration(self):
        with tempfile.TemporaryDirectory() as folder, patch.dict(
            os.environ, ANDROID_AVD_HOME=folder, LOCALAPPDATA=folder
        ):
            root = Path(folder)
            source = root / "normal.avd"
            source.mkdir()
            (root / "normal.ini").write_text(f"path={source}\ntarget=android-34\n", encoding="utf-8")
            (source / "config.ini").write_text("hw.lcd.width=1080\n", encoding="utf-8")
            (source / "userdata-qemu.img").touch()
            name, env = separate_demo_avd("normal")
            self.assertEqual(name, "normal_Demo")
            self.assertEqual(os.environ["ANDROID_AVD_HOME"], folder)
            demo_home = Path(env["ANDROID_AVD_HOME"])
            self.assertNotEqual(root, demo_home)
            destination = demo_home / f"{name}.avd"
            self.assertEqual(list(destination.iterdir()), [destination / "config.ini"])
            self.assertEqual((source / "config.ini").read_bytes(), (destination / "config.ini").read_bytes())
            self.assertIn(f"path={destination}\n", (demo_home / f"{name}.ini").read_text(encoding="utf-8"))


@unittest.skipUnless(MOSQUITTO, "Mosquitto lokal diperlukan untuk demo MQTT")
class BillingDemoTest(unittest.TestCase):
    def setUp(self):
        lab = Lab()
        self.lab = lab.__enter__()
        self.addCleanup(lab.__exit__)
        self.normal = telemetry(p=330, e=1000, relay=[1, 1, 1, 1], **MONTH_START)
        self.feeder = KeepAlive(self.lab)
        self.feeder.set("Normal", self.normal)
        self.feeder.start()
        self.addCleanup(self.feeder.close)

    def test_manual_cost_alerts_and_replay(self):
        for key, spent, alert in [
            ("10", 112500, None), ("11", 130500, "forecast"),
            ("12", 135000, "near"), ("13", 150000, "limit"),
            ("13", 150000, "limit"), ("10", 112500, None),
        ]:
            base = start_billing(self.feeder, self.normal, OPERATOR, prepaid=False)
            self.assertIsNone(self.lab.monitor.snapshot()["billing"]["alert"])
            result = billing_step(self.feeder, self.normal, base, key)
            self.assertEqual(result["mode"], "postpaid")
            self.assertEqual((result["month"], result["alert"]), (spent, alert))
            if key == "11":
                self.assertEqual(result["forecast"], 157500)
        self.assertFalse(self.lab.monitor.billing.purchases())
        self.assertTrue(self.lab.commands.empty())

    def test_automatic_prepaid_and_reset(self):
        for cycle in range(2):
            base = start_billing(self.feeder, self.normal, OPERATOR, prepaid=True)
            self.assertEqual(base, 1000 + cycle * 100)
            self.assertEqual(len(self.lab.monitor.billing.purchases()), cycle + 1)
            for key, percent in zip(COST_STEPS, [75, 87, 90, 100], strict=True):
                result = billing_step(self.feeder, self.normal, base, key)
                self.assertEqual(result["percent"], percent)
                self.assertEqual(result["used_cost"], result["month"])
                self.assertFalse(result["reset"])
                self.assertEqual(self.feeder.data["alarm"], 0)
                self.assertEqual(self.feeder.data["relay"], [1, 1, 1, 1])
            self.feeder.set("Normal", {**self.normal, "e": self.feeder.data["e"]})
            self.assertIsNone(self.lab.monitor.snapshot()["billing"]["alert"])
        self.assertEqual(self.lab.monitor.history.reset_id, 0)
        self.assertTrue(self.lab.commands.empty())
