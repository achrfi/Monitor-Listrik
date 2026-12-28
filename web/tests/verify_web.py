"""Run python -m web.tests.verify_web from the project root after building Flutter Web."""

import copy
import os
import re
import socket
import threading
from datetime import datetime
from pathlib import Path
from unittest.mock import Mock, patch

from playwright.sync_api import sync_playwright
from waitress import serve

from web.app import LIVE_VIEWERS
from web.tests.mqtt_lab import CONFIG, Lab, telemetry, wifi


def verify(page, lab):
    def check():
        tree = page.locator("body").aria_snapshot()
        assert not re.search(
            "dummy|simulasi|demo|mock|test mode|data palsu", tree, re.IGNORECASE
        ), tree
        return tree

    def button(name):
        page.get_by_role("button", name=name, exact=True).first.click(force=True)

    def visible(label, timeout=4000):
        page.get_by_text(label, exact=False).first.wait_for(timeout=timeout)
        check()

    def capture(name):
        if os.getenv("SCREENSHOTS"):
            page.screenshot(path=Path(os.environ["SCREENSHOTS"]) / (name + ".png"))

    def layouts(name, label):
        for width in (320, 390, 768, 1280):
            page.set_viewport_size({"width": width, "height": 850 if width < 900 else 980})
            visible(label)
            capture(f"{name}-{width}")

    def confirm(key, value):
        topic = lab.config.prefix + "/set/" + key
        actual = lab.commands.get(timeout=2)
        assert actual == (topic, str(value), False), actual
        name, _, index = key.partition("/")
        if index:
            config[name][int(index) - 1] = value
        else:
            config[name] = value
        lab.send("konfig", config, True)
        lab.wait(lambda s: s["commands"][key]["status"] == "confirmed")
        print("OK", topic, value, "retain=False")

    page.set_default_timeout(5000)
    page.wait_for_selector("flutter-view", state="attached")
    page.locator("flt-semantics-placeholder").evaluate("el => el.click()")
    visible("Akses operator")
    layouts("login", "Akses operator")
    button("Panduan koneksi")
    visible("Jalankan broker MQTT dan server")
    button("Tutup")
    button("Hubungkan")
    visible("Isi token operator")
    page.get_by_role("textbox").first.click(force=True)
    page.keyboard.type("lab-operator")
    page.keyboard.press("Enter")
    visible("Broker terhubung")
    visible("Menunggu data perangkat")
    visible("— W")
    capture("empty")
    lab.send("telemetri", telemetry(p=0))
    visible("0,0 W")
    visible("— kWh")
    assert "0,000 kWh" not in check()
    visible("ESP32 online")
    capture("warmup")
    # Observe the real Flutter semantics tree after rendering, not fetch/SSE callbacks.
    page.evaluate("""() => {
      const target = document.querySelector('flt-semantics-host');
      window.drawn = {};
      const seen = new Set();
      const observer = new MutationObserver(() => {
        for (const p of [111,222]) {
          if (target.textContent.includes(`${p},0 W`) && !seen.has(p)) {
            seen.add(p);
            requestAnimationFrame(() => requestAnimationFrame(() => {
              window.drawn[p] = performance.timeOrigin + performance.now();
            }));
          }
        }
      });
      observer.observe(target, {childList:true, subtree:true, characterData:true});
    }""")
    times = []
    for power in (111, 222):
        lab.send("telemetri", telemetry(p=power))
        lab.wait(lambda s, power=power: s["telemetri"]["p"] == power)
        at = lab.monitor.snapshot()["telemetri"]["at"]
        times.append(datetime.fromisoformat(at).timestamp() * 1000)
        if power == 111:
            page.wait_for_timeout(350)  # Test stimulus only; never a UI refresh.
    page.wait_for_function("Object.keys(window.drawn).length === 2")
    frames = page.evaluate("window.drawn")
    latencies = [round(frames[str(p)] - t, 1) for p, t in zip([111, 222], times)]
    print(
        "Interval ms:",
        round(times[1] - times[0], 1),
        "111/222 W latency ms:",
        latencies,
        flush=True,
    )
    assert 200 <= times[1] - times[0] <= 500
    assert all(0 <= t <= 300 for t in latencies)
    visible("25% dari batas")
    layouts("summary", "222,0 W")
    lab.send("telemetri", telemetry(v=None, p=None, i=None, f=None, pf=None, e=None, alarm=1))
    visible("PZEM tidak terbaca")
    visible("Belum terukur")
    visible("— W")
    capture("pzem")
    lab.send("telemetri", telemetry(alarm=2))
    visible("Alarm [2] Sensor suhu bermasalah")
    lab.send("telemetri", telemetry(p=810, i=3.6))
    visible("Daya mendekati batas")
    visible("810,0 W dari 900 W")
    assert "Alarm [0] Normal" not in check()
    capture("near-limit")
    lab.send("telemetri", telemetry(p=815, i=3.6, t=[30, 55, 32, 58], suhu=58, alarm=4))
    visible("Colokan 2: 55,0 °C")
    visible("Colokan 4: 58,0 °C")
    visible("815,0 W dari 900 W")
    lab.send("telemetri", telemetry(p=990, i=4.4, alarm=3))
    visible("Alarm [3] Beban berlebih")
    visible("110% dari batas")
    capture("overload")
    lab.send(
        "telemetri",
        telemetry(alarm=4, suhu=61, t=[28, 30, 61, None], status="SUHU TINGGI - colokan diputus"),
    )
    lab.send(
        "event", {"kode": "overheat", "teks": "Suhu colokan 3 61.0 C (batas 55). Colokan diputus."}
    )
    visible("Alarm [4] Suhu tinggi")
    visible("Colokan 3: 61,0 °C")
    assert "Kejadian terakhir" not in check() and "Suhu colokan 3" not in check()
    capture("alarm")
    layouts("alarm", "Alarm [4] Suhu tinggi")
    page.set_viewport_size({"width": 390, "height": 850})
    button("Kelola")
    visible("Suhu dan aktivitas")
    visible("Alarm [4] Suhu tinggi")
    button("Ringkasan")
    page.set_viewport_size({"width": 1280, "height": 980})
    lab.send("telemetri", telemetry())
    visible("Alarm [0] Normal")
    button("Lihat riwayat")
    visible("Suhu colokan 3")
    button("Ringkasan")
    visible("Alarm [0] Normal")
    button("Colokan")
    visible("angka prioritas terbesar diputus lebih dulu")
    visible("Relay terlapor: OFF")
    visible("Saklar terlapor: ON")
    visible("maks 61,0 °C")
    visible("Relay ON:")
    for width in [320, 390, 768]:
        page.set_viewport_size({"width": width, "height": 850})
        visible("Suhu dan aktivitas")
        capture(f"outlets-{width}")
    page.set_viewport_size({"width": 1280, "height": 980})
    lab.send("telemetri", telemetry())
    capture("outlets")
    button("Saklar 3 OFF")
    assert lab.commands.get(timeout=2) == (lab.config.prefix + "/set/saklar/3", "0", False)
    visible("Menunggu konfirmasi")
    capture("pending")
    config = copy.deepcopy(CONFIG)
    config["saklar"][2] = 0
    lab.send("konfig", config, True)
    visible("Saklar terlapor: OFF")
    assert "Terkonfirmasi" not in check()
    for n in range(1, 5):
        if n != 3:
            button(f"Saklar {n} OFF")
            confirm(f"saklar/{n}", 0)
        on = page.get_by_role("button", name=f"Saklar {n} ON", exact=True)
        on.click()
        confirm(f"saklar/{n}", 1)
    assert "Permintaan ON" not in check()
    visible("Relay terlapor: OFF")
    lab.send("telemetri", telemetry(relay=[1, 1, 1, 1]))
    page.get_by_text("Relay terlapor: OFF", exact=False).first.wait_for(state="hidden")
    visible("Relay terlapor: ON")
    visible("1 perubahan")
    button("Riwayat")
    visible("Suhu colokan 3")
    visible("Maksimum")
    layouts("history", "Daya aktif total")
    button("24 jam")
    visible("Minimum")
    button("6 jam")
    button("Energi")
    visible("Energi kumulatif")
    capture("history")
    button("Suhu")
    visible("Suhu per colokan")
    visible("Batas saat ini 55 °C")
    layouts("temperature", "Suhu per colokan")
    probe = page.get_by_role("button", name=re.compile("Colokan 3"))
    probe.first.click(force=True)
    visible("Suhu Colokan 3")
    visible("61,0 °C")
    capture("temperature-single")
    probe.first.click(force=True)
    visible("Suhu per colokan")
    graph = page.get_by_text("Grafik Suhu per colokan", exact=False).first
    graph.click(force=True)
    visible("Pilihan ·")
    capture("temperature-inspect")
    button("Ke terbaru")
    visible("Terakhir ·")
    lab.send("telemetri", telemetry())
    button("Pengaturan")
    visible("Angka 1 paling dipertahankan")
    visible("Batas proteksi")
    config["wifi"] = wifi()
    lab.send("konfig", config, True)
    lab.send("telemetri", telemetry())
    visible("Wi-Fi aktif: Lab A")
    layouts("settings", "Batas proteksi")
    page.set_viewport_size({"width": 390, "height": 850})
    page.get_by_role("button", name="Pakai Lab B").click()
    visible("Ganti Wi-Fi ESP32?")
    capture("wifi-confirm")
    button("Batal")
    assert lab.commands.empty()
    page.get_by_role("button", name="Pakai Lab B").click()
    button("Pindahkan ESP32")
    assert lab.commands.get(timeout=3) == (lab.config.prefix + "/set/wifi", "1232", False)
    visible("Menunggu ESP32 tersambung")
    lab.send("status", "offline", True)
    visible("Data terakhir")
    lab.send("status", "online", True)
    config["wifi"] = wifi(124, 2)
    lab.send("konfig", config, True)
    lab.send("telemetri", telemetry())
    visible("Wi-Fi aktif: Lab B")
    capture("wifi-active")
    # The lab uses plain loopback MQTT. Substitute only the TLS publisher so
    # even test credentials never travel over a plaintext MQTT connection.
    config["wifi"]["add"] = True
    lab.send("konfig", config, True)
    lab.send("telemetri", telemetry())
    page.get_by_role("button", name="Tambah jaringan").click()
    visible("Wi-Fi aktif tetap terhubung")
    page.mouse.move(180, 600)
    page.mouse.wheel(0, 1600)
    page.get_by_role("button", name="Batal", exact=True).click()
    assert lab.commands.empty()
    page.get_by_role("button", name="Tambah jaringan").click()
    for width in (1280, 768, 320, 390):
        page.set_viewport_size({"width": width, "height": 850})
        page.mouse.move(width // 2, 650)
        page.mouse.wheel(0, 1600)
        page.wait_for_function("""() => {
            const b = Array.from(document.querySelectorAll('[role=button]'))
              .find(el => el.textContent.includes('Simpan') || el.getAttribute('aria-label') === 'Simpan');
            return b && b.getBoundingClientRect().bottom <= innerHeight;
        }""")
        capture(f"wifi-add-{width}")
    lab.send("telemetri", telemetry())
    save = page.get_by_role("button", name="Simpan", exact=True)
    save.click()
    visible("Isi nama Wi-Fi")
    page.get_by_role("textbox", name="Nama Wi-Fi").last.click()
    page.keyboard.insert_text("Lab C")
    save.click()
    visible("Gunakan 8")
    page.get_by_role("textbox", name="Sandi Wi-Fi").last.click()
    page.keyboard.insert_text("sample only")
    lab.send("telemetri", telemetry())
    with patch.object(lab.bridge, "provision", Mock(return_value=98765)) as provision:
        save.click()
        visible("Menunggu ESP32 menyimpan")
        provision.assert_called_once_with(124, "Lab C", "sample only")
        lab.monitor.published(98765)
        config["wifi"]["session"] = 125
        config["wifi"]["ssids"].append(b"Lab C".hex())
        lab.send("konfig", config, True)
        visible("Pakai Lab C")
        visible("Wi-Fi aktif: Lab B")
        assert "sample only" not in check()
        assert lab.commands.empty()
    lab.send("telemetri", telemetry())
    page.set_viewport_size({"width": 1280, "height": 980})
    capture("settings")
    for idx, (key, label, value) in enumerate(
        [("batas", "Daya (W)", 950), ("trip", "Suhu (°C)", 58)]
    ):
        box = page.get_by_role("textbox", name=["50–2000", "40–80"][idx]).last
        box.click()
        page.wait_for_function(
            "document.activeElement.tagName === 'INPUT' || document.activeElement.tagName === 'TEXTAREA'"
        )
        page.keyboard.insert_text(str(value))
        assert str(value) in check()
        button("Kirim " + label)
        confirm(key, value)
        visible("Terlapor: " + str(value))
    for n in range(1, 5):
        lab.send("telemetri", telemetry())
        page.get_by_role("button", name=f"Prioritas colokan {n}").click()
        page.get_by_role("menuitem", name=str(n + 4), exact=True).click(force=True)
        confirm(f"prio/{n}", n + 4)
    page.get_by_role("checkbox").click(force=True)
    confirm("mute", 1)
    page.get_by_role("checkbox", name="Bisukan buzzer: ON", checked=True).wait_for()
    page.get_by_role("checkbox").click(force=True)
    assert lab.commands.get(timeout=2) == (lab.config.prefix + "/set/mute", "0", False)
    visible("Menunggu konfirmasi")
    visible("Perangkat offline", 8000)
    visible("Waktu konfirmasi habis", 6000)
    assert page.get_by_role("checkbox").is_disabled()
    assert page.get_by_role("button", name="Kirim Daya").is_disabled()
    capture("timeout")
    lab.send("telemetri", telemetry())
    visible("ESP32 online")
    lab.send("status", "offline", True)
    visible("Data terakhir")
    capture("offline")
    button("Colokan")
    visible("Kontrol dinonaktifkan")
    assert page.get_by_role("button", name="Saklar 1 OFF").is_disabled()
    lab.stop_broker()
    visible("Broker terputus")
    lab.start_broker()
    lab.bootstrap()
    lab.wait(lambda s: s["broker"] and s["konfig"] == CONFIG)
    visible("Broker terhubung")
    visible("Data terakhir")
    assert not lab.monitor.snapshot()["ready"]
    lab.send("telemetri", telemetry())
    visible("ESP32 online")
    assert lab.commands.empty()
    # Use the same authenticated session across billing modes and breakpoints.
    def energy(total):
        lab.send("telemetri", telemetry(
            e=total, kwh_hari=1.5, kwh_bulan=31.5, hari=11, hari_bulan=30,
        ))

    def enter(label, value):
        page.get_by_role("textbox", name=label).last.click()
        page.keyboard.insert_text(value)

    energy(100)
    button("Manajemen Listrik")
    visible("Estimasi tagihan akhir bulan")
    button("Atur biaya")
    button("Simpan")
    visible("Isi tarif")
    enter("Tarif (Rp/kWh)", "1500")
    enter("Anggaran per bulan", "100000")
    button("Simpan")
    visible("Rp47.250")
    visible("Rp135.000")
    visible("Prediksi melebihi anggaran")
    capture("postpaid")
    page.set_viewport_size({"width": 390, "height": 850})
    energy(100)
    button("Atur biaya")
    button("Prabayar")
    button("Simpan")
    visible("Belum ada pembelian token")
    energy(100)
    page.get_by_role("button", name="Catat isi ulang").click()
    enter("Nominal dibayar", "100000")
    enter("Energi diterima", "65,0")
    capture("purchase")
    energy(100)
    button("Simpan")
    visible("Tarif isi ulang terakhir")
    energy(115)
    visible("Rp23.077")
    visible("15 kWh")
    visible("65 kWh")
    visible("90 kWh")
    visible("23,1% dari kWh")
    visible("Rp138.462")
    layouts("prepaid", "Riwayat pembelian token")
    energy(115)
    button("Catat isi ulang")
    enter("Nominal dibayar", "1950000")
    enter("Energi diterima", "1300")
    button("Simpan")
    visible("1300 kWh")
    visible("0% dari kWh")
    energy(180.5)
    visible("65,5 kWh")
    assert "1300,000 kWh" not in check()
    assert lab.commands.empty()
    page.set_viewport_size({"width": 390, "height": 850})
    button("Ringkasan")
    visible("Biaya terminal")
    button("Biaya")
    visible("Manajemen Listrik")
    lab.send("telemetri", telemetry(e=None, alarm=1))
    visible("Menunggu energi PZEM")
    assert page.get_by_role("button", name="Catat isi ulang").is_disabled()
    button("Keluar")
    visible("Akses operator")
    print("OK: retained, SSE, controls, relay, history, timeout, reconnect, logout")


if __name__ == "__main__":
    with Lab() as lab, sync_playwright() as playwright:
        with socket.socket() as sock:
            sock.bind(("127.0.0.1", 0))
            port = sock.getsockname()[1]
        threading.Thread(
            target=serve,
            args=(lab.app,),
            kwargs={"host": "127.0.0.1", "port": port, "threads": LIVE_VIEWERS + 4},
            daemon=True,
        ).start()
        browser = playwright.chromium.launch(channel=os.getenv("BROWSER_CHANNEL"))
        page = browser.new_page(viewport={"width": 1280, "height": 980})
        errors = []
        page.on("pageerror", lambda e: errors.append(str(e)))
        page.goto(f"http://127.0.0.1:{port}")
        try:
            verify(page, lab)
            assert not errors, errors
        except Exception:
            print(page.locator("body").aria_snapshot()[:1400], errors)
            raise
        finally:
            browser.close()
