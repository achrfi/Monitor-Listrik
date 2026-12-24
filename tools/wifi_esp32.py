"""Provision Wi-Fi via the local Windows desktop and ESP32 serial port only."""

import argparse
import ctypes
import re
import subprocess
import sys
import threading
import time
import tkinter as tk
from ipaddress import IPv4Address
from tkinter import messagebox, ttk

import serial


def first_window(port):
    if sys.platform != "win32":
        return True
    # Windows menutup handle saat proses pengaturan ini berakhir.
    create = ctypes.WinDLL("kernel32", use_last_error=True).CreateMutexW
    create.argtypes = (ctypes.c_void_p, ctypes.c_int, ctypes.c_wchar_p)
    create.restype = ctypes.c_void_p
    if not create(None, False, f"Local\\MonitorListrik-WiFi-{port.upper()}"):
        raise ctypes.WinError(ctypes.get_last_error())
    return ctypes.get_last_error() != 183  # ERROR_ALREADY_EXISTS


def request(port, command, parse):
    link = serial.Serial(baudrate=115200, timeout=0.2, write_timeout=2)
    link.port = port
    link.dtr = link.rts = False
    for attempt in range(3):
        try:
            link.open()
            break
        except OSError as exc:
            if isinstance(exc, PermissionError) or "PermissionError" in str(exc):
                if attempt < 2:
                    time.sleep(0.3)
                    continue
                raise ValueError(
                    f"Akses {port} ditolak. Tutup jendela Atur-WiFi lain atau aplikasi "
                    "yang sedang memakai port ini, lalu coba lagi."
                ) from exc
            raise ValueError(
                f"Tidak bisa membuka {port}. Periksa kabel USB dan nomor port di Device Manager."
            ) from exc
    with link:
        time.sleep(0.4)
        link.reset_input_buffer()
        # Ulangi hanya pertanyaan baca-saja. Jangan kirim ulang sandi atau pindah Wi-Fi.
        readonly = command in (b"wifi list", b"wifi status")
        for _ in range(3 if readonly else 1):
            link.write(command + b"\n")
            stop = time.monotonic() + (4 if readonly else 12)
            response = bytearray()
            while time.monotonic() < stop:
                response.extend(link.read(512))
                if len(response) > 8192:
                    del response[:-4096]
                result = parse(response)
                if result is not None:
                    return result
    raise TimeoutError(f"{port} terbuka, tetapi ESP32 belum memberi balasan lengkap.")


def parse_networks(response):
    # Tunggu sampai seluruh daftar diterima, termasuk saat output sensor berselang.
    reply = re.search(rb">> (\d+) jaringan tersimpan \(maks (\d+)\):", response)
    if not reply:
        return None
    count, limit = map(int, reply.groups())
    names = re.findall(
        rb"   (\d+)\. (.{1,32})  \(sandi \d+ karakter\)", response[reply.end() :]
    )
    by_index = {int(index): name.decode("utf-8") for index, name in names}
    if set(by_index) != set(range(1, count + 1)):
        return None
    return [by_index[i] for i in range(1, count + 1)], limit


def send_wifi(port, name, password):
    ssid = name.encode()
    key = password.encode()
    if (
        not 1 <= len(ssid) <= 32
        or not (8 <= len(key) <= 63 or re.fullmatch(rb"[0-9a-fA-F]{64}", key))
        or any(x in name + password for x in "\r\n\t\0")
    ):
        raise ValueError(
            "SSID harus 1–32 byte dan sandi 8–63 byte atau 64 digit heksadesimal."
        )
    ack = re.compile(
        rb'>> tersimpan: "'
        + re.escape(ssid)
        + rb'" \(\d+ jaringan di daftar\)|>> daftar penuh',
    )
    result = request(port, b"wifi add\t" + ssid + b"\t" + key, ack.search)
    if result[0] == b">> daftar penuh":
        raise ValueError(
            "Daftar penuh. Pilih jaringan tersimpan untuk memperbarui sandinya."
        )


def laptop_wifi():
    def output(*args):
        try:
            return subprocess.check_output(
                args,
                timeout=8,
                creationflags=subprocess.CREATE_NO_WINDOW,
                stdin=subprocess.DEVNULL,
                stderr=subprocess.PIPE,
            ).decode("utf-8", "replace")
        except (OSError, subprocess.SubprocessError) as exc:
            raise ValueError(
                f"Windows gagal membaca Wi-Fi laptop ({args[0]}). "
                "Periksa koneksi Wi-Fi dan izin lokasi Windows, lalu coba lagi."
            ) from exc

    info = output("netsh", "wlan", "show", "interfaces", "interface=Wi-Fi")
    match = re.search(r"^[ \t]*SSID[ \t]*: ([^\r\n]+)", info, re.MULTILINE)
    if not match or "\ufffd" in match[1] or "\t" in match[1]:
        raise ValueError("Hubungkan laptop ke Wi-Fi 2,4 GHz terlebih dahulu.")
    address = output(
        "powershell.exe",
        "-NoProfile",
        "-Command",
        "(Get-NetIPAddress -InterfaceAlias Wi-Fi -AddressFamily IPv4 -AddressState Preferred "
        "| Where-Object { $_.IPAddress -notlike '169.254.*' } | Select-Object -First 1).IPAddress",
    ).strip()
    if not address:
        raise ValueError("Wi-Fi laptop belum mendapat alamat IPv4.")
    return match[1], str(IPv4Address(address))


def wifi_status(port):
    pattern = re.compile(
        rb'>> wifi status=(\d+) ssid="([^\r\n]{0,32})" ip=([\d.]+) rssi='
    )
    reply = request(port, b"wifi status", pattern.search)
    if reply[1] != b"3" or reply[3] == b"0.0.0.0":
        return None, None
    return reply[2].decode("utf-8", "replace"), reply[3].decode("ascii")


def use_wifi(port, name, address):
    if not 1 <= len(name.encode()) <= 32 or any(c in name for c in "\r\n\t\0"):
        raise ValueError("Periksa SSID Wi-Fi laptop.")
    command = f"wifi use\t{IPv4Address(address)}\t{name}".encode()
    try:
        reply = request(
            port,
            command,
            re.compile(
                rb"wifi (pilihan diterima|belum tersimpan)|>> pakai: wifi add "
            ).search,
        )
    except TimeoutError:
        current, ip = wifi_status(port)
        if current == name:
            return (
                f"ESP32 terhubung ke “{current}” ({ip}). Periksa broker di Ringkasan."
            )
        state = f"masih di “{current}”" if current else "belum terhubung"
        raise ValueError(
            f"{port} merespons. ESP32 {state}. Permintaan pindah ke “{name}” belum "
            "terkonfirmasi. Cek Wi-Fi ESP32 sebelum mencoba lagi."
        ) from None
    # Firmware lama membalas dengan bantuan umum saat tidak mengenali `wifi use`.
    if reply[1] is None:
        raise ValueError(
            f"{port} merespons, tetapi firmware tidak mengenali perintah “wifi use”. "
            "Gunakan firmware Monitor Listrik dengan MQTT privat dan dukungan "
            "Pakai Wi-Fi laptop. Tidak perlu memasukkan sandi lagi."
        )
    if reply[1] != b"pilihan diterima":
        raise ValueError("Tambahkan jaringan laptop ke daftar ESP32 dulu.")
    return f"ESP32 akan mencoba “{name}”. Klik Cek Wi-Fi ESP32 untuk melihat hasilnya."


def error_message(port, exc):
    if isinstance(exc, (ValueError, TimeoutError)):
        return str(exc)
    if isinstance(exc, serial.SerialTimeoutException):
        return f"Pengiriman melalui {port} melewati batas waktu. Periksa sambungan USB."
    return f"Komunikasi di {port} terputus. Periksa sambungan USB, lalu coba lagi."


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--port", default="COM7")
    port = parser.parse_args().port
    root = tk.Tk()
    title = f"Monitor Listrik | Wi-Fi ESP32 ({port})"
    root.title(title)
    root.withdraw()
    try:
        if not first_window(port):
            messagebox.showinfo(
                title,
                f"Atur-WiFi untuk {port} sudah terbuka. Pilih jendelanya dari taskbar.",
                parent=root,
            )
            root.destroy()
            return
        names, limit = request(port, b"wifi list", parse_networks)
    except (OSError, ValueError) as exc:
        messagebox.showerror(title, error_message(port, exc), parent=root)
        root.destroy()
        return

    form = ttk.Frame(root, padding=18)
    form.pack(fill="both", expand=True)
    status = tk.StringVar(value=f"{len(names)} dari {limit} jaringan tersimpan")
    ttk.Label(form, textvariable=status).pack(anchor="w")
    ttk.Label(form, text="Wi-Fi 2,4 GHz · Ketik SSID baru atau pilih dari daftar").pack(
        anchor="w", pady=(14, 4)
    )
    ssid = tk.StringVar()
    network = ttk.Combobox(form, textvariable=ssid, values=names, width=45)
    network.pack(fill="x")
    ttk.Label(form, text="Sandi Wi-Fi").pack(anchor="w", pady=(12, 4))
    key = ttk.Entry(form, show="*")
    key.pack(fill="x")

    def refresh(*_):
        key.delete(0, "end")
        update = ssid.get() in names
        save.configure(
            text="Ganti sandi" if update else "Tambah jaringan",
            state="normal"
            if ssid.get() and (update or len(names) < limit)
            else "disabled",
        )

    def run(label, action, done):
        # Jangan blokir jendela saat Windows membaca Wi-Fi atau ESP32 sedang sibuk.
        status.set(label)
        enabled = [widget for widget in controls if not widget.instate(["disabled"])]
        for widget in enabled:
            widget.configure(state="disabled")
        root.protocol("WM_DELETE_WINDOW", root.bell)

        def finish(value, error):
            root.protocol("WM_DELETE_WINDOW", root.destroy)
            for widget in enabled:
                widget.configure(state="normal")
            status.set(f"{len(names)} dari {limit} jaringan tersimpan")
            if error:
                messagebox.showerror(title, error, parent=root)
            else:
                done(value)

        def work():
            try:
                result = action()
            except (OSError, ValueError) as exc:
                root.after(0, finish, None, error_message(port, exc))
            else:
                root.after(0, finish, result, None)

        threading.Thread(target=work).start()

    def submit():
        name, password = ssid.get(), key.get()
        run(
            "Menyimpan jaringan…",
            lambda: send_wifi(port, name, password),
            lambda _: saved(name),
        )

    def saved(name):
        if name not in names:
            names.append(name)
            network.configure(values=names)
        status.set(f"{len(names)} dari {limit} jaringan tersimpan")
        ssid.set("")
        messagebox.showinfo(
            title,
            f"“{name}” tersimpan di ESP32.\nSandi akan dipakai saat menyambung ke jaringan itu.",
            parent=root,
        )

    def follow_laptop(info):
        name, address = info
        if name not in names:
            ssid.set(name)
            key.focus_set()
            messagebox.showinfo(
                title,
                "Isi sandi dan tambahkan jaringan ini dulu, lalu coba lagi.",
                parent=root,
            )
            return
        run(
            f"Meminta ESP32 pindah ke “{name}”…",
            lambda: use_wifi(port, name, address),
            lambda message: messagebox.showinfo(title, message, parent=root),
        )

    def show_status(info):
        name, ip = info
        text = (
            f"Wi-Fi ESP32: “{name}”\nIP: {ip}"
            if name
            else "ESP32 belum terhubung ke Wi-Fi."
        )
        messagebox.showinfo(title, text, parent=root)

    save = ttk.Button(form, command=submit)
    save.pack(anchor="e", pady=(14, 0))
    ttk.Separator(form).pack(fill="x", pady=12)
    follow = ttk.Button(
        form,
        text="Pakai Wi-Fi laptop",
        command=lambda: run("Membaca Wi-Fi laptop…", laptop_wifi, follow_laptop),
    )
    follow.pack(fill="x")
    check = ttk.Button(
        form,
        text="Cek Wi-Fi ESP32",
        command=lambda: run(
            "Membaca status ESP32…", lambda: wifi_status(port), show_status
        ),
    )
    check.pack(fill="x", pady=(8, 0))
    controls = (network, key, save, follow, check)
    ssid.trace_add("write", refresh)
    refresh()
    root.deiconify()
    network.focus_set()
    root.mainloop()


if __name__ == "__main__":
    main()
