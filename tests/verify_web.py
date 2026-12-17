"""Run with project root on PYTHONPATH and a built Flutter Web app."""

import copy
import os
import re
import socket
import threading
from datetime import datetime
from pathlib import Path

from mqtt_lab import CONFIG, Lab, telemetry
from playwright.sync_api import sync_playwright
from waitress import serve

from server.app import LIVE_VIEWERS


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
    lab.send(
        "telemetri",
        telemetry(alarm=4, suhu=61, t=[28, 30, 61, None], status="SUHU TINGGI - colokan diputus"),
    )
    lab.send(
        "event", {"kode": "overheat", "teks": "Suhu colokan 3 61.0 C (batas 55). Colokan diputus."}
    )
    visible("Alarm [4] Suhu tinggi")
    visible("Suhu colokan 3")
    capture("alarm")
    for width in [320, 390, 768]:
        page.set_viewport_size({"width": width, "height": 850})
        visible("Alarm [4] Suhu tinggi")
        capture(f"alarm-{width}")
    page.set_viewport_size({"width": 1280, "height": 980})
    lab.send("telemetri", telemetry())
    visible("Alarm [0] Normal")
    button("Colokan")
    visible("Relay terlapor:  OFF")
    visible("Saklar terlapor: ON")
    capture("outlets")
    button("Saklar 3 OFF")
    assert lab.commands.get(timeout=2) == (lab.config.prefix + "/set/saklar/3", "0", False)
    visible("Menunggu konfirmasi")
    capture("pending")
    config = copy.deepcopy(CONFIG)
    config["saklar"][2] = 0
    lab.send("konfig", config, True)
    visible("Terkonfirmasi")
    for n in range(1, 5):
        if n != 3:
            button(f"Saklar {n} OFF")
            confirm(f"saklar/{n}", 0)
        on = page.get_by_role("button", name=f"Saklar {n} ON", exact=True)
        on.click()
        confirm(f"saklar/{n}", 1)
    visible("Permintaan ON · Terkonfirmasi")
    visible("Relay terlapor:  OFF")
    lab.send("telemetri", telemetry(relay=[1, 1, 1, 1]))
    page.get_by_text("Relay terlapor:  OFF", exact=False).first.wait_for(state="hidden")
    visible("Relay terlapor:  ON")
    button("Riwayat")
    visible("Suhu colokan 3")
    button("6 jam")
    button("Energi")
    visible("Energi kumulatif")
    capture("history")
    button("Pengaturan")
    visible("Batas proteksi")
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
        button(f"{5 - n} [v]")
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
    capture("timeout")
    lab.send("telemetri", telemetry())
    visible("ESP32 online")
    lab.send("status", "offline", True)
    visible("Data terakhir")
    capture("offline")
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
        browser = playwright.chromium.launch()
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
