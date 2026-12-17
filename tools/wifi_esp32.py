"""Provision Wi-Fi via the local Windows desktop and ESP32 serial port only."""

import argparse
import re
import subprocess
import time
import tkinter as tk
from ipaddress import IPv4Address
from tkinter import messagebox, ttk

import serial


def request(port, command, parse):
    link = serial.Serial(baudrate=115200, timeout=0.2, write_timeout=2)
    link.port = port
    link.dtr = link.rts = False
    link.open()
    with link:
        time.sleep(0.4)
        link.reset_input_buffer()
        link.write(command + b"\n")
        stop = time.monotonic() + 12
        response = bytearray()
        while time.monotonic() < stop:
            response.extend(link.read(512))
            result = parse(response)
            if result is not None:
                return result
    raise TimeoutError("ESP32 belum memberi konfirmasi.")


def parse_networks(response):
    # Tunggu sampai seluruh daftar diterima, termasuk saat output sensor berselang.
    reply = re.search(rb">> (\d+) jaringan tersimpan \(maks (\d+)\):", response)
    if not reply:
        return None
    count, limit = map(int, reply.groups())
    names = re.findall(rb"   (\d+)\. (.{1,32})  \(sandi \d+ karakter\)", response[reply.end() :])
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
        raise ValueError("SSID harus 1–32 byte dan sandi 8–63 byte atau 64 digit heksadesimal.")
    ack = re.compile(
        rb'>> tersimpan: "' + re.escape(ssid) + rb'" \(\d+ jaringan di daftar\)|>> daftar penuh',
    )
    result = request(port, b"wifi add\t" + ssid + b"\t" + key, ack.search)
    if result[0] == b">> daftar penuh":
        raise ValueError("Daftar penuh. Pilih jaringan tersimpan untuk memperbarui sandinya.")


def laptop_wifi():
    def output(*args):
        return subprocess.check_output(
            args, timeout=8, creationflags=subprocess.CREATE_NO_WINDOW
        ).decode("utf-8", "replace")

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


def use_wifi(port, name, address):
    if not 1 <= len(name.encode()) <= 32 or any(c in name for c in "\r\n\t\0"):
        raise ValueError("Periksa SSID Wi-Fi laptop.")
    command = f"wifi use\t{IPv4Address(address)}\t{name}".encode()
    reply = request(
        port, command, re.compile(rb">> wifi (pilihan diterima|belum tersimpan)").search
    )
    if reply[1] != b"pilihan diterima":
        raise ValueError("Tambahkan jaringan laptop ke daftar ESP32 dulu.")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--port", default="COM7")
    port = parser.parse_args().port
    root = tk.Tk()
    title = f"Monitor Listrik | Wi-Fi ESP32 ({port})"
    root.title(title)
    root.withdraw()
    port_error = f"Periksa USB dan {port}. Tutup Serial Monitor, lalu coba lagi."
    try:
        names, limit = request(port, b"wifi list", parse_networks)
    except (OSError, ValueError) as exc:
        messagebox.showerror(
            title, str(exc) if isinstance(exc, ValueError) else port_error, parent=root
        )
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
            state="normal" if ssid.get() and (update or len(names) < limit) else "disabled",
        )

    def submit():
        name = ssid.get()
        try:
            send_wifi(port, name, key.get())
        except ValueError as exc:
            messagebox.showerror(title, str(exc), parent=root)
            return
        except OSError:
            messagebox.showerror(title, port_error, parent=root)
            return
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

    def follow_laptop():
        try:
            name, address = laptop_wifi()
            if name not in names:
                ssid.set(name)
                key.focus_set()
                raise ValueError("Isi sandi dan tambahkan jaringan ini dulu, lalu coba lagi.")
            use_wifi(port, name, address)
        except ValueError as exc:
            messagebox.showerror(title, str(exc), parent=root)
            return
        except (OSError, subprocess.SubprocessError):
            messagebox.showerror(title, port_error, parent=root)
            return
        messagebox.showinfo(
            title,
            f"ESP32 akan mencoba “{name}”.\nPeriksa status ESP32 di Ringkasan.",
            parent=root,
        )

    save = ttk.Button(form, command=submit)
    save.pack(anchor="e", pady=(14, 0))
    ttk.Separator(form).pack(fill="x", pady=12)
    ttk.Button(form, text="Pakai Wi-Fi laptop", command=follow_laptop).pack(fill="x")
    ssid.trace_add("write", refresh)
    refresh()
    root.deiconify()
    network.focus_set()
    root.mainloop()


if __name__ == "__main__":
    main()
