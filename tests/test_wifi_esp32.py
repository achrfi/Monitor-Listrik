import subprocess
import unittest
from unittest.mock import MagicMock, call, patch

from tools import wifi_esp32 as wifi


class WifiTest(unittest.TestCase):
    def setUp(self):
        self.link = MagicMock()
        for target, value in (
            ("serial.Serial", MagicMock(return_value=self.link)),
            ("time.sleep", MagicMock()),
            ("time.monotonic", MagicMock(side_effect=range(100))),
        ):
            mock = patch(f"tools.wifi_esp32.{target}", value)
            mock.start()
            self.addCleanup(mock.stop)

    def test_retry_list_after_partial_reply(self):
        self.link.read.side_effect = [
            b">> 1 jaringan tersimpan (maks 8):\n",
            b"   1. par",
            b"",
            b">> 1 jaringan tersimpan (maks 8):\nP=0.0W\n",
            b"   1. Lab USB  (sandi 9 karakter)\n",
        ]
        self.assertEqual(
            wifi.request("COM7", b"wifi list", wifi.parse_networks), (["Lab USB"], 8)
        )
        self.assertEqual(self.link.write.call_args_list, [call(b"wifi list\n")] * 2)

    def test_busy_port_retry_before_sending_once(self):
        self.link.open.side_effect = [PermissionError(), None]
        self.link.read.side_effect = [b">> wifi pilihan ", b"diterima\n"]
        result = wifi.use_wifi("COM7", "Lab USB", "192.0.2.1")
        self.assertIn("akan mencoba", result)
        self.link.write.assert_called_once_with(b"wifi use\t192.0.2.1\tLab USB\n")

    def test_busy_port_is_distinct_from_timeout(self):
        self.link.open.side_effect = PermissionError()
        with self.assertRaisesRegex(ValueError, "Akses COM7 ditolak"):
            wifi.wifi_status("COM7")
        self.link.write.assert_not_called()

    def test_legacy_firmware_returns_help_instead_of_ack(self):
        self.link.read.side_effect = [
            b">> pakai: wifi ",
            b"add <nama> <sandi> | wifi del <nama> | wifi list",
        ]
        with self.assertRaisesRegex(ValueError, "firmware tidak mengenali"):
            wifi.use_wifi("COM7", "Lab USB", "192.0.2.1")
        self.link.write.assert_called_once()

    def test_unsupported_command_distinct_from_unsaved_network(self):
        self.link.read.return_value = b">> wifi belum tersimpan\n"
        with self.assertRaisesRegex(ValueError, "Tambahkan jaringan"):
            wifi.use_wifi("COM7", "Lab USB", "192.0.2.1")

    def test_missing_ack_checks_status_instead_of_resending(self):
        self.link.read.side_effect = [b""] * 11 + [
            b'>> wifi status=3 ssid="Lab USB" ip=192.0.2.2 rssi=-61\n'
        ]
        result = wifi.use_wifi("COM7", "Lab USB", "192.0.2.1")
        self.assertIn("192.0.2.2", result)
        self.assertEqual(
            self.link.write.call_args_list,
            [call(b"wifi use\t192.0.2.1\tLab USB\n"), call(b"wifi status\n")],
        )

    def test_missing_ack_still_on_old_wifi(self):
        self.link.read.side_effect = [b""] * 11 + [
            b'>> wifi status=3 ssid="old" ip=192.0.2.2 rssi=-61\n'
        ]
        with self.assertRaisesRegex(ValueError, "masih di"):
            wifi.use_wifi("COM7", "Lab USB", "192.0.2.1")

    def test_password_not_replayed_or_displayed(self):
        self.link.read.return_value = b""
        with self.assertRaises(TimeoutError) as caught:
            wifi.send_wifi("COM7", "Lab USB", "test only")
        self.link.write.assert_called_once()
        self.assertNotIn("test only", wifi.error_message("COM7", caught.exception))

    def test_laptop_failure_does_not_blame_usb(self):
        with (
            patch.object(subprocess, "CREATE_NO_WINDOW", 0, create=True),
            patch.object(
                subprocess,
                "check_output",
                side_effect=subprocess.TimeoutExpired("netsh", 8),
            ),
            self.assertRaisesRegex(ValueError, "Wi-Fi laptop"),
        ):
            wifi.laptop_wifi()
        self.link.open.assert_not_called()
