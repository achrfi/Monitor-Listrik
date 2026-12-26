"""Demo interaktif skenario daya, suhu dan biaya di emulator Android.

Semua telemetri berasal dari laboratorium MQTT/SQLite terisolasi. Skrip ini
tidak menghubungi broker privat, server asli, atau ESP32 fisik.
"""

import logging
import os
import re
import shutil
import socket
import subprocess
import sys
import threading
import time
import traceback
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
logger = logging.getLogger(__name__)
PACKAGE = "com.monitorlistrik.monitor_listrik"
AVD_DEFAULT = "Monitor_Listrik"
NORMAL_PORT = 5564  # Khusus Mulai-Emulator.cmd; jangan reset data aplikasi di sini.
APK = ROOT / "app/build/app/outputs/flutter-apk/app-release.apk"
LAB_LOGIN = "lab-operator"  # token sementara mqtt_lab; bukan token operator asli

RATE = 1_500
BUDGET = 150_000
MONTH_START = {"hari": 1, "hari_bulan": 30, "kwh_bulan": 0, "kwh_hari": 0}
# Pilihan: nama bukti, kWh bulan ini, kode peringatan backend, tampilan APK.
COST_STEPS = {
    "10": ("biaya-75", 75, None, "Indikator kuning, tanpa notifikasi"),
    "11": ("biaya-prediksi", 87, "forecast", "Prediksi melebihi anggaran"),
    "12": ("biaya-90", 90, "near", "Anggaran hampir habis"),
    "13": ("biaya-100", 100, "limit", "Batas anggaran tercapai"),
}

NO_WINDOW = getattr(subprocess, "CREATE_NO_WINDOW", 0) if os.name == "nt" else 0


def log_tail(path, lines=12):
    try:
        return "\n".join(path.read_text(encoding="utf-8", errors="replace").splitlines()[-lines:])
    except OSError:
        return ""


def find_adb():
    candidates = [
        os.environ.get("MONITOR_ADB"),
        Path(os.environ.get("TEMP", "")) / "codex-iot-android/platform-tools/adb.exe",
        Path(os.environ.get("LOCALAPPDATA", "")) / "Android/Sdk/platform-tools/adb.exe",
        shutil.which("adb"),
    ]
    for item in candidates:
        if item:
            path = Path(item)
            if path.is_file():
                return path
    raise RuntimeError(
        "adb.exe tidak ditemukan. Setel MONITOR_ADB atau pasang Android platform-tools."
    )


def find_emulator():
    candidates = [
        os.environ.get("MONITOR_EMULATOR"),
        Path(os.environ.get("TEMP", "")) / "codex-iot-android/emulator/emulator.exe",
        Path(os.environ.get("LOCALAPPDATA", "")) / "Android/Sdk/emulator/emulator.exe",
        shutil.which("emulator"),
    ]
    for item in candidates:
        if item:
            path = Path(item)
            if path.is_file():
                return path
    raise RuntimeError(
        "emulator.exe tidak ditemukan. Setel MONITOR_EMULATOR atau pasang Android emulator."
    )


def find_mosquitto():
    if os.environ.get("MOSQUITTO_BIN"):
        path = Path(os.environ["MOSQUITTO_BIN"])
        if path.is_file():
            return path
    candidates = [
        Path(os.environ.get("LOCALAPPDATA", ""))
        / "MonitorListrik/mosquitto/mosquitto.exe",
        shutil.which("mosquitto"),
    ]
    for item in candidates:
        if item:
            path = Path(item)
            if path.is_file():
                return path
    raise RuntimeError(
        "mosquitto.exe tidak ditemukan. Jalankan Mulai-Privat.cmd atau pasang Mosquitto."
    )


def run_capture(args, timeout=30, check=True):
    try:
        result = subprocess.run(
            [str(arg) for arg in args],
            check=False,
            capture_output=True,
            text=True,
            encoding="utf-8",
            errors="replace",
            timeout=timeout,
            stdin=subprocess.DEVNULL,
            creationflags=NO_WINDOW,
        )
    except subprocess.TimeoutExpired as exc:
        raise RuntimeError(f"Perintah habis waktu: {' '.join(map(str, args[:2]))}") from exc
    if check and result.returncode != 0:
        detail = (result.stderr or result.stdout).strip()
        raise RuntimeError(
            f"Perintah gagal ({result.returncode}): {' '.join(map(str, args[:2]))}"
            + (f"\n{detail}" if detail else "")
        )
    return result


def adb_devices(adb):
    result = run_capture([adb, "devices"], timeout=15)
    devices = {}
    for line in result.stdout.splitlines():
        parts = line.split()
        if len(parts) >= 2 and parts[0].startswith("emulator-"):
            devices[parts[0]] = parts[1]
    return devices


def port_free(port):
    try:
        with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as sock:
            sock.bind(("127.0.0.1", port))
    except OSError:
        return False
    return True


def free_port():
    with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as sock:
        sock.bind(("127.0.0.1", 0))
        return sock.getsockname()[1]


def separate_demo_avd(avd):
    """Use only the hardware profile when the normal emulator owns the AVD lock."""
    home = Path(os.environ.get("ANDROID_USER_HOME", Path.home() / ".android"))
    source = Path(os.environ.get("ANDROID_AVD_HOME", home / "avd")) / f"{avd}.ini"
    if not source.is_file():
        raise RuntimeError("Profil AVD tidak ditemukan. Tutup emulator biasa lalu ulangi demo.")
    fields = dict(
        line.split("=", 1) for line in source.read_text(encoding="utf-8-sig").splitlines()
        if "=" in line
    )
    if not fields.get("path") or not fields.get("target"):
        raise RuntimeError("Profil AVD tidak lengkap. Tutup emulator biasa lalu ulangi demo.")
    config = Path(fields["path"]) / "config.ini"
    name = f"{avd}_Demo"
    directory = Path(os.environ["LOCALAPPDATA"]) / "MonitorListrik" / "demo-avd"
    data = directory / f"{name}.avd"
    data.mkdir(parents=True, exist_ok=True)
    # Never copy userdata, snapshots, keys or other files from the normal Android session.
    shutil.copyfile(config, data / "config.ini")
    (directory / f"{name}.ini").write_text(
        f"avd.ini.encoding=UTF-8\npath={data}\ntarget={fields['target']}\n", encoding="utf-8"
    )
    return name, {**os.environ, "ANDROID_AVD_HOME": str(directory)}


def ensure_emulator(adb, run_dir):
    devices = adb_devices(adb)
    avd = os.environ.get("MONITOR_AVD", AVD_DEFAULT)
    if devices.get("emulator-5562") == "device":
        name = run_capture(
            [adb, "-s", "emulator-5562", "shell", "getprop", "ro.boot.qemu.avd_name"]
        ).stdout.strip()
        if name in (avd, f"{avd}_Demo"):
            return "emulator-5562"
    emulator = find_emulator()
    avds = run_capture([emulator, "-list-avds"], timeout=20).stdout.splitlines()
    if avd not in [line.strip() for line in avds]:
        raise RuntimeError(f"AVD '{avd}' tidak ditemukan. Daftar: {', '.join(avds) or '-'}")
    port = next(
        (
            p for p in range(5562, 5582, 2)
            if p != NORMAL_PORT and f"emulator-{p}" not in devices
            and port_free(p) and port_free(p + 1)
        ),
        None,
    )
    if port is None:
        raise RuntimeError("Tidak ada port emulator kosong di 5562-5580.")
    serial = f"emulator-{port}"
    env = None
    if f"emulator-{NORMAL_PORT}" in devices:
        avd, env = separate_demo_avd(avd)
        print("Emulator biasa aktif. Demo memakai profil Android terpisah.")
    emulator_log = run_dir / "emulator.log"
    print(f"Menjalankan emulator AVD {avd} di port {port} (dengan audio)...")
    log_file = emulator_log.open("wb")
    try:
        process = subprocess.Popen(
            [
                str(emulator),
                "-avd",
                avd,
                "-port",
                str(port),
                "-read-only",
                "-no-snapshot",
                "-no-boot-anim",
                "-gpu",
                "swiftshader_indirect",
                "-feature",
                "-Vulkan",
            ],
            env=env,
            stdin=subprocess.DEVNULL,
            stdout=log_file,
            stderr=subprocess.STDOUT,
            creationflags=getattr(subprocess, "CREATE_NEW_PROCESS_GROUP", 0),
        )
    except OSError as exc:
        raise RuntimeError(f"Gagal menjalankan emulator: {exc}") from exc
    finally:
        log_file.close()
    deadline = time.monotonic() + 180
    last_note = 0.0
    while time.monotonic() < deadline:
        if adb_devices(adb).get(serial) == "device":
            booted = run_capture(
                [adb, "-s", serial, "shell", "getprop", "sys.boot_completed"],
                timeout=15,
                check=False,
            ).stdout.strip()
            if booted == "1":
                actual = run_capture(
                    [adb, "-s", serial, "shell", "getprop", "ro.boot.qemu.avd_name"]
                ).stdout.strip()
                if actual != avd:
                    raise RuntimeError(f"AVD di {serial} berbeda. Aplikasi tidak diubah.")
                print(f"Emulator siap: {serial}")
                return serial
        if process.poll() is not None:
            detail = log_tail(emulator_log)
            raise RuntimeError(
                "Emulator berhenti sebelum siap."
                + (f"\n{detail}" if detail else "")
            )
        if time.monotonic() - last_note > 15:
            last_note = time.monotonic()
            print("  menunggu emulator selesai boot...")
        time.sleep(1.5)
    raise RuntimeError("Emulator tidak selesai boot dalam 180 detik. Lihat logs/demo-skenario.")


class Adb:
    def __init__(self, adb, serial):
        self.adb = Path(adb)
        self.serial = serial

    def run(self, *args, timeout=30, check=True):
        return run_capture(
            [self.adb, "-s", self.serial, *args], timeout=timeout, check=check
        )

    def shell(self, command, timeout=30, check=True):
        return self.run("shell", command, timeout=timeout, check=check)

    def bytes(self, *args, timeout=30):
        result = subprocess.run(
            [str(self.adb), "-s", self.serial, *[str(arg) for arg in args]],
            check=False,
            capture_output=True,
            timeout=timeout,
            stdin=subprocess.DEVNULL,
            creationflags=NO_WINDOW,
        )
        if result.returncode != 0:
            raise RuntimeError(result.stderr.decode("utf-8", "replace").strip())
        return result.stdout


def capture(adb, run_dir, name):
    png = b""
    for _ in range(3):
        png = adb.bytes("exec-out", "screencap", "-p")
        if png.startswith(b"\x89PNG"):
            break
        time.sleep(0.3)
    if not png.startswith(b"\x89PNG"):
        raise RuntimeError("Tangkapan layar emulator kosong atau gagal.")
    path = run_dir / f"{name}.png"
    path.write_bytes(png)
    (run_dir / f"{name}-notification.txt").write_text(
        adb.shell("dumpsys notification --noredact").stdout, encoding="utf-8"
    )
    (run_dir / f"{name}-vibration.txt").write_text(
        adb.shell("dumpsys vibrator_manager").stdout, encoding="utf-8"
    )
    print(f"  Bukti disimpan: {path}")
    return path


class KeepAlive:
    def __init__(self, lab):
        self.lab = lab
        self.stop = threading.Event()
        self.lock = threading.Lock()
        self.label = "Normal"
        self.data = None
        self.thread = threading.Thread(target=self._run, daemon=True)

    def start(self):
        self.thread.start()

    def set(self, label, data):
        with self.lock:
            self.lab.send("telemetri", data)
            # A purchase must use this frame, not the previous PZEM reading.
            self.lab.wait(lambda s: s["ready"] and all(
                s["telemetri"][key] == value for key, value in data.items()
            ))
            self.label = label
            self.data = data

    def _run(self):
        while not self.stop.wait(2.0):
            with self.lock:
                # A late frame with a lower e would look like a PZEM reset.
                if self.data is not None:
                    try:
                        self.lab.send("telemetri", self.data)
                    except (AssertionError, RuntimeError, OSError) as exc:
                        logger.warning("Gagal mengirim telemetri demo: %s", exc)

    def close(self):
        self.stop.set()
        self.thread.join(timeout=3)


def setup_lab(adb, lab, mlab, run_dir):
    seen = threading.Event()

    def app(env, start):
        if env.get("PATH_INFO") == "/api/state/stream":
            seen.set()
        return lab.app(env, start)

    port = free_port()
    from waitress import serve

    logging.getLogger("waitress").setLevel(logging.ERROR)
    threading.Thread(
        target=serve,
        args=(app,),
        kwargs={"host": "127.0.0.1", "port": port, "threads": 10},
        daemon=True,
    ).start()
    adb.run("reverse", f"tcp:{port}", f"tcp:{port}")
    try:
        adb.shell(f"pm clear {PACKAGE}")
        adb.shell(f"pm grant {PACKAGE} android.permission.POST_NOTIFICATIONS", check=False)
        adb.shell("settings put global zen_mode 0", check=False)
        adb.shell("settings put system haptic_feedback_enabled 1", check=False)
        adb.shell("settings put global heads_up_notifications_enabled 1", check=False)
        adb.shell("cmd media_session volume --stream 4 --set 7", check=False)
        adb.shell("svc power stayon true")
        adb.shell("input keyevent KEYCODE_WAKEUP")
        adb.shell("wm dismiss-keyguard", check=False)
        size = adb.shell("wm size").stdout
        match = re.search(r"Override size:\s*(\d+)x(\d+)", size) or re.search(
            r"Physical size:\s*(\d+)x(\d+)", size
        )
        if not match or (int(match.group(1)), int(match.group(2))) != (1080, 2280):
            raise RuntimeError(
                "Skrip ini dikalibrasi untuk emulator 1080x2280 (AVD Monitor_Listrik). "
                f"Ukuran layar terbaca: {size.strip()}"
            )
        print("Mereset data aplikasi uji dan login ke laboratorium...")
        adb.shell(f"am start -W -S -n {PACKAGE}/.MainActivity", timeout=40)
        time.sleep(2.0)
        adb.shell("input tap 540 1360")
        time.sleep(0.8)
        adb.shell(
            "input keyevent KEYCODE_MOVE_END "
            + " ".join(["KEYCODE_DEL"] * 32)
        )
        adb.shell(f"input text http://127.0.0.1:{port}")
        time.sleep(0.5)
        # The keyboard moves the form by different amounts on a fresh AVD.
        adb.shell("input keyevent KEYCODE_TAB")
        time.sleep(0.5)
        adb.shell(f"input text {LAB_LOGIN}")
        time.sleep(0.5)
        adb.shell("input keyevent KEYCODE_ENTER")
        if not seen.wait(12):
            try:
                capture(adb, run_dir, "login-gagal")
            except (RuntimeError, OSError) as exc:
                logger.warning("Gagal menyimpan bukti login: %s", exc)
            raise RuntimeError("Aplikasi belum membuka SSE. Periksa emulator lalu coba lagi.")
        print("Aplikasi terhubung ke backend laboratorium.")
        lab.send("konfig", dict(mlab.CONFIG, wifi=dict(mlab.wifi(), add=True)), True)
        time.sleep(2.0)
        return port
    except Exception:
        adb.run("reverse", "--remove", f"tcp:{port}", check=False)
        raise


def fmt_state(data):
    relay = "".join(str(x) for x in data["relay"])
    temps = ", ".join(
        "—" if t is None else f"{t:.1f}" for t in data["t"]
    )
    return (
        f"P={data['p']:.0f} W  suhu=[{temps}] C  "
        f"alarm={data['alarm']}  relay={relay}"
    )


def start_billing(feeder, normal, operator, *, prepaid):
    """Start a fresh simulated month without rewinding the cumulative meter."""
    lab = feeder.lab
    client = lab.app.test_client()
    base = feeder.data["e"]
    feeder.set("Awal bulan", {**normal, **MONTH_START, "e": base})

    def save(path, **values):
        revision = lab.monitor.snapshot()["billing"]["revision"]
        result = client.post(path, headers=operator, json={"revision": revision, **values})
        if result.status_code not in (200, 201):
            raise RuntimeError(f"Gagal menyiapkan biaya demo (HTTP {result.status_code}).")

    # A valid frame with no budget re-arms the APK for intentional replays.
    mode = "prepaid" if prepaid else "postpaid"
    save("/api/billing", mode=mode, budget=None, rate_cents=RATE * 100)
    if prepaid:
        save("/api/billing/purchases", amount=RATE * 100, wh=100_000)
    save("/api/billing", mode=mode, budget=BUDGET, rate_cents=RATE * 100)
    return base


def billing_step(feeder, normal, base, choice):
    _, kwh, expected, label = COST_STEPS[choice]
    feeder.set(label, {
        **normal, "e": base + kwh, "kwh_bulan": kwh, "kwh_hari": 3,
        "hari": 25, "hari_bulan": 30,
    })
    billing = feeder.lab.monitor.snapshot()["billing"]
    if billing["alert"] != expected or billing["month"] != kwh * RATE or billing["reset"]:
        raise RuntimeError("Biaya demo tidak sesuai. Ulangi skenario tanpa mengubah tarif atau anggaran.")
    return billing


def rupiah(amount):
    return f"Rp{amount:,}".replace(",", ".")


def main():
    try:
        return run()
    except KeyboardInterrupt:
        print("\nDemo dihentikan.")
        return 0
    except (RuntimeError, OSError, AssertionError, ValueError) as exc:
        print(f"\nGAGAL: {exc}")
        if os.environ.get("MONITOR_DEMO_TRACE"):
            traceback.print_exc()
        return 1


def run():
    print("=== DEMO MONITOR LISTRIK: DAYA, SUHU & BIAYA ===")
    print("Data sintetis dari MQTT/SQLite laboratorium terisolasi.")
    print("Tidak mengirim perintah ke server asli atau ESP32 fisik.\n")
    if not APK.is_file():
        raise RuntimeError(f"APK belum ada: {APK}")
    adb_exe = find_adb()
    mosquitto = find_mosquitto()
    os.environ["MOSQUITTO_BIN"] = str(mosquitto)
    run_dir = ROOT / "logs" / "demo-skenario" / time.strftime("%Y%m%d-%H%M%S")
    run_dir.mkdir(parents=True, exist_ok=True)
    print(f"Folder bukti: {run_dir}")

    serial = ensure_emulator(adb_exe, run_dir)
    adb = Adb(adb_exe, serial)
    print(f"Memasang APK terbaru di {serial}...")
    result = adb.run("install", "-r", str(APK), timeout=120, check=False)
    if result.returncode != 0 or "Success" not in result.stdout:
        raise RuntimeError(
            "Instalasi APK gagal:\n" + (result.stdout + result.stderr).strip()
        )

    sys.path[:0] = [str(ROOT), str(ROOT / "tests")]
    try:
        import mqtt_lab as mlab
    except Exception as exc:
        raise RuntimeError(
            "Dependensi laboratorium belum siap. Jalankan Mulai-Privat.cmd sekali. "
            f"Detail: {exc}"
        ) from exc

    with mlab.Lab() as lab:
        port = None
        feeder = None
        try:
            port = setup_lab(adb, lab, mlab, run_dir)
            normal = mlab.telemetry(
                p=330, i=1.6, t=[30.4, 31.2, 32.0, 31.4], suhu=32.0,
                relay=[1, 1, 1, 1], alarm=0, status="NORMAL",
                e=1000, **MONTH_START,
            )
            daya90 = mlab.telemetry(
                p=810, i=3.7, t=[30.4, 31.2, 32.0, 31.4], suhu=32.0,
                relay=[1, 1, 1, 1], alarm=0, status="NORMAL",
            )
            overload = mlab.telemetry(
                p=990, i=4.6, t=[30.4, 31.2, 32.0, 31.4], suhu=32.0,
                relay=[1, 1, 1, 1], alarm=3, status="BEBAN BERLEBIH",
            )
            suhu90 = mlab.telemetry(
                p=330, i=1.6, t=[30.4, 31.2, 49.5, 49.5], suhu=49.5,
                relay=[1, 1, 1, 1], alarm=0, status="NORMAL",
            )
            suhu_lewat = mlab.telemetry(
                p=520, i=2.4, t=[30.4, 31.2, 58.0, 62.0], suhu=62.0,
                relay=[1, 1, 0, 0], alarm=4, status="SUHU TINGGI - colokan diputus",
            )
            feeder = KeepAlive(lab)
            feeder.set("Normal", normal)
            feeder.start()
            time.sleep(1.5)
            print("\nSiap. Emulator menampilkan Ringkasan normal dan data dijaga segar.\n")

            def apply(name, label, data, delay=3.2, evidence=False, prefix=""):
                data = {**data, **MONTH_START, "e": feeder.data["e"]}
                feeder.set(label, data)
                print(f"[{label}] {fmt_state(data)}")
                time.sleep(delay)
                if evidence:
                    capture(adb, run_dir, f"{prefix}-{name}")

            def reset_normal(delay=4.0):
                if feeder.data["kwh_bulan"] > 0:
                    adb.shell("cmd statusbar collapse")
                    time.sleep(0.5)
                    adb.shell("input tap 108 2050")  # Ringkasan
                apply("normal", "Normal", normal, delay=delay)
                print("  Normal: peringatan daya, suhu dan biaya dibersihkan.")

            def demo_biaya(choice=None):
                automatic = choice is None
                adb.shell("cmd statusbar collapse")
                adb.shell(f"am start -W -n {PACKAGE}/.MainActivity")
                time.sleep(0.5)
                adb.shell("input tap 756 2050")  # Biaya, layar 1080x2280
                base = start_billing(feeder, normal, mlab.OPERATOR, prepaid=automatic)
                mode = "Prabayar: token Rp150.000 (100 kWh)" if automatic else "Pascabayar"
                print(f"\n{mode} | {rupiah(RATE)}/kWh | Anggaran {rupiah(BUDGET)}")
                print("Tab Biaya: daya dan suhu normal. Peringatan biaya memakai notifikasi biasa.")
                time.sleep(1.5)
                for key in COST_STEPS if automatic else [choice]:
                    name, _, alert, label = COST_STEPS[key]
                    billing = billing_step(feeder, normal, base, key)
                    print(f"  {rupiah(billing['month'])} terpakai | "
                          f"Prediksi {rupiah(billing['forecast'])} | {label}")
                    time.sleep(4 if automatic else 2)
                    if automatic:
                        capture(adb, run_dir, name)
                        if alert:
                            adb.shell("cmd statusbar expand-notifications")
                            try:
                                time.sleep(1.5)
                                capture(adb, run_dir, f"{name}-panel")
                            finally:
                                adb.shell("cmd statusbar collapse")
                print("  Pilih 7 untuk melihat notifikasi atau 5 untuk kembali normal.")

            def full_demo():
                print(
                    "\nDemo lengkap: normal -> daya 90% -> overload -> normal -> "
                    "suhu 90% -> suhu lewat batas -> normal -> biaya prabayar.\n"
                )
                reset_normal(3.0)
                apply(
                    "daya-90", "Daya 90% (810 W dari 900 W)", daya90,
                    delay=5.0, evidence=True, prefix="01",
                )
                print("  Cek: notifikasi 'Daya mendekati batas', bunyi alarm, getaran.\n")
                apply(
                    "overload", "Daya berlebih (990 W dari 900 W)", overload,
                    delay=5.0, evidence=True, prefix="02",
                )
                print("  Cek: notifikasi 'Batas daya tercapai', bunyi alarm, getaran.\n")
                reset_normal(4.0)
                apply(
                    "suhu-90", "Suhu 90% batas (49,5 C di Colokan 3 & 4)", suhu90,
                    delay=4.5, evidence=True, prefix="03",
                )
                print(
                    "  Cek: garis suhu Colokan 3 & 4 hampir penuh; belum ada alarm "
                    "karena batas suhu 55 C.\n"
                )
                apply(
                    "suhu-lewat", "Suhu lewat batas (58 C & 62 C)", suhu_lewat,
                    delay=5.0, evidence=True, prefix="04",
                )
                print(
                    "  Cek: notifikasi 'Suhu tinggi', bunyi alarm, getaran, "
                    "Colokan 3 & 4 OFF.\n"
                )
                reset_normal(3.0)
                demo_biaya()
                print("Demo lengkap selesai. Telemetri terakhir tetap dijaga segar.")

            while True:
                print("\n--- MENU DEMO ---")
                print("1. Daya 90%              (810 W / 900 W)")
                print("2. Daya berlebih         (990 W / 900 W)")
                print("3. Suhu 90% batas        (49,5 C, Colokan 3 & 4)")
                print("4. Suhu lewat batas      (58 C / 62 C, Colokan 3 & 4)")
                print("5. Reset normal          (330 W, suhu normal, tanpa peringatan biaya)")
                print("6. Demo lengkap otomatis (daya, suhu, lalu biaya)")
                print("7. Buka panel notifikasi")
                print("8. Tutup panel notifikasi")
                print("9. Simpan bukti sekarang (screenshot + log notifikasi/getaran)")
                print("\n--- MANAJEMEN LISTRIK | ANGGARAN Rp150.000 ---")
                print("10. Anggaran 75%         (Rp112.500, indikator kuning saja)")
                print("11. Prediksi berlebih    (Rp157.500 di akhir bulan)")
                print("12. Anggaran 90%         (Rp135.000, hampir habis)")
                print("13. Anggaran 100%        (Rp150.000, batas tercapai)")
                print("14. Demo biaya otomatis  (prabayar, semua tahap + panel notifikasi)")
                print("0. Keluar")
                try:
                    choice = input("Pilih [0-14]: ").strip()
                except EOFError:
                    break
                if choice == "0":
                    break
                try:
                    if choice == "1":
                        if feeder.label != "Normal":
                            reset_normal(4.0)
                        apply("daya-90", "Daya 90% (810 W dari 900 W)", daya90)
                        print("  Notifikasi 'Daya mendekati batas' + alarm + getaran.")
                    elif choice == "2":
                        if feeder.label != "Daya 90% (810 W dari 900 W)":
                            reset_normal(4.0)
                        apply("overload", "Daya berlebih (990 W dari 900 W)", overload)
                        print("  Notifikasi 'Batas daya tercapai' + alarm + getaran.")
                    elif choice == "3":
                        if feeder.label != "Normal":
                            reset_normal(4.0)
                        apply("suhu-90", "Suhu 90% batas (49,5 C di Colokan 3 & 4)", suhu90)
                        print("  Garis Colokan 3 & 4 hampir penuh; suhu belum memicu alarm.")
                    elif choice == "4":
                        if feeder.label not in (
                            "Normal",
                            "Suhu 90% batas (49,5 C di Colokan 3 & 4)",
                        ):
                            reset_normal(4.0)
                        apply("suhu-lewat", "Suhu lewat batas (58 C & 62 C)", suhu_lewat)
                        print("  Notifikasi 'Suhu tinggi' + alarm + getaran; Colokan 3 & 4 OFF.")
                    elif choice == "5":
                        reset_normal(3.0)
                    elif choice == "6":
                        full_demo()
                    elif choice == "7":
                        adb.shell("cmd statusbar expand-notifications")
                        time.sleep(1.0)
                        print("  Panel notifikasi dibuka di emulator.")
                    elif choice == "8":
                        adb.shell("cmd statusbar collapse")
                        time.sleep(0.5)
                        print("  Panel notifikasi ditutup.")
                    elif choice == "9":
                        safe = re.sub(r"[^a-z0-9]+", "-", feeder.label.lower()).strip("-")
                        capture(adb, run_dir, f"manual-{safe or 'bukti'}")
                    elif choice in COST_STEPS:
                        demo_biaya(choice)
                    elif choice == "14":
                        demo_biaya()
                    else:
                        print("  Pilihan tidak dikenal.")
                except KeyboardInterrupt:
                    raise
                except (RuntimeError, OSError, AssertionError, ValueError) as exc:
                    print(f"  Gagal menjalankan pilihan: {exc}")

            print(
                "\nSelesai. Emulator dibiarkan menyala dengan tampilan terakhir. "
                "Untuk kembali ke server asli, keluar akun lalu login ulang di APK."
            )
        finally:
            if feeder is not None:
                feeder.close()
            if port is not None:
                adb.run("reverse", "--remove", f"tcp:{port}", check=False)


if __name__ == "__main__":
    sys.exit(main())
