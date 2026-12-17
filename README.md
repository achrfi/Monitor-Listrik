# Monitor Listrik

Flutter Web dan Android menampilkan satu terminal ESP32 melalui **ESP32 ↔ broker MQTT ↔ Flask ↔ Flutter**. Flask menyimpan riwayat di SQLite. Aplikasi hanya memerlukan alamat Flask dan token operator.

## Setelah clone

1. Siapkan broker MQTT dengan TLS, akun terpisah untuk ESP32 dan Flask, serta izin topik sesuai bagian [Data dan kendali](#data-dan-kendali). Sertifikat server harus mencakup nama mDNS laptop dan, jika Flask terhubung melalui loopback, IP `127.0.0.1`.
2. Salin `terminal_pintar/mqtt_local.example.h` menjadi `terminal_pintar/mqtt_local.h`. Isi ID perangkat, MAC unik, nama broker, port, akun perangkat dan sertifikat CA publik. Untuk sketch `terminal_pintar/terminal_pintar.ino`, gunakan Arduino ESP32 dengan PubSubClient, OneWire, DallasTemperature dan PZEM004Tv30.
3. Ikuti [konfigurasi dan build Windows](#menjalankan-di-windows-dengan-broker-lain). Gunakan ID perangkat yang sama, akun Flask, `tls: true`, port TLS broker dan `ca_file` untuk CA privat. Konfigurasi lokal dan hasil build tidak disertakan dalam repo.

## Windows dengan Mosquitto portabel yang sudah dikonfigurasi

Jalankan dari direktori proyek setelah laptop tersambung ke Wi-Fi:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\Mulai-Privat.ps1
```

Masuk ke **http://127.0.0.1:8080/** dengan token operator pada terminal. Dashboard hanya mendengarkan di laptop kecuali skrip dipanggil dengan `-AllowLanDashboard`. TLS melindungi jalur MQTT, bukan HTTP dashboard. Skrip memakai kembali broker jika masih aktif; menutup Flask tidak menghentikan broker.

Mosquitto portabel dan berkas TLS berada di `%LOCALAPPDATA%\MonitorListrik\`. Broker menerima MQTT di port `18883` pada antarmuka IPv4 laptop dengan TLS minimum 1.2, akun terpisah, dan izin per topik. Flask memakai `127.0.0.1:18883` sehingga pergantian Wi-Fi tidak memindahkan koneksi lokalnya. `history_host` di `server/data/mqtt.json` hanya mempertahankan identitas riwayat SQLite untuk broker yang sama, bukan alamat koneksi. Hapus opsi tersebut jika beralih ke broker lain.

Salinan kerja di `terminal_pintar/` memakai akun ESP32 dan CA dari `mqtt_local.h` yang diabaikan Git. Simpan header, binary, kunci privat, serta berkas akun secara privat. Jangan salin akun Flask ke perangkat atau Flutter. Sketch memakai waktu NTP sebelum memeriksa sertifikat. ZIP unduhan tetap berisi kode asli.

Untuk mengatur Wi-Fi 2,4 GHz, hubungkan ESP32 lewat USB, tutup Serial Monitor dan klik dua kali **`Atur-WiFi.cmd`** (COM7). Untuk port lain, sesuaikan perintah ini (memerlukan `pyserial` dan Tkinter):

```powershell
.\.venv\Scripts\pythonw.exe tools\wifi_esp32.py --port COM7
```

Ketik SSID baru lalu pilih **Tambah jaringan**, atau pilih SSID tersimpan dari daftar lalu **Ganti sandi**. Nama dan sandi boleh mengandung spasi. ESP32 menyimpan hingga 8 jaringan secara permanen. Saat masih tersambung, menyimpan tidak memutus koneksi atau menguji sandi baru. Saat koneksi putus, ESP32 mencoba jaringan tersimpan yang terlihat mulai dari sinyal terkuat. Untuk memulai pemindaian ulang secara manual, tutup dialog lalu kirim `wifi connect` di Serial Monitor (115200 baud, Newline). Ini memutus Wi-Fi sementara dan tidak memaksa SSID tertentu.

Untuk pindah jaringan, hubungkan laptop ke SSID tujuan. Buka `Atur-WiFi.cmd` dan pilih **Pakai Wi-Fi laptop**. Ini mengirim SSID serta IPv4 adaptor `Wi-Fi` lewat USB, lalu meminta ESP32 memprioritaskan SSID tersebut pada pemindaian berikutnya. Jika SSID belum tersimpan, tambahkan dulu dan tekan tombol itu lagi. ESP32 menyimpan IP per jaringan, mencoba pencarian nama laptop melalui mDNS saat perlu, dan memverifikasi nama `<nama-laptop>.local` terhadap sertifikat TLS meskipun IP diberikan lewat USB. Bila mDNS diblokir dan IP berubah, ulangi **Pakai Wi-Fi laptop**. Tidak perlu upload ulang hanya untuk mengganti IP.

Jika Wi-Fi tersambung tetapi broker belum tersambung selama 45 detik dan ada beberapa jaringan tersimpan, ESP32 memindai ulang untuk mencoba jaringan berikutnya. Laptop harus aktif, jaringan harus mengizinkan komunikasi antarklien, dan saat boot ESP32 memerlukan waktu NTP untuk validasi sertifikat. Periksa **Broker terhubung**, **ESP32 online** dan waktu pembaruan di Ringkasan. Skrip tidak mengubah firewall.

## Menjalankan di Windows dengan broker lain

1. **Broker** — Gunakan broker privat yang sudah dipakai ESP32, dengan akses terbatas ke `terminalpintar/<ID perangkat>/…`. Cocokkan host, port, ID, dan akun yang diizinkan. Mengubah alamat di Flask tidak memindahkan ESP32. ZIP acuan menyebut broker publik, port 1883, tanpa TLS, dan ID contoh `ISI_ID_UNIK`. Backend menolak ID tersebut. Pastikan nilai sebenarnya pada perangkat terpasang sebelum menghubungkan aplikasi.
2. **Konfigurasi** — Dari direktori proyek, buat salinan lokal bila belum ada:

   ```powershell
   New-Item -ItemType Directory -Force server\data | Out-Null
   if (!(Test-Path server\data\mqtt.json)) {
       Copy-Item server\mqtt.example.json server\data\mqtt.json
   }
   notepad server\data\mqtt.json
   ```

   Isi `host` tanpa skema URL, `port` sebagai angka, `device_id` persis termasuk kapitalisasi, `username`, `password`, dan `tls`. Biarkan kedua kolom akun kosong hanya bila broker lokal tidak memakai autentikasi. `tls: true` mengatur koneksi Flask ke listener TLS broker, bukan koneksi firmware. `ca_file` dapat menunjuk ke CA privat (path absolut atau relatif terhadap JSON); `null` memakai CA sistem. Simpan kredensial backend hanya di `server/data/` yang diabaikan Git.
3. **Build** — Jika belum ada hasil build, jalankan dengan Flutter (terverifikasi 3.50.3, Dart 3.14.3). Android memerlukan SDK dan JDK:

   ```powershell
   cd app
   flutter pub get
   flutter analyze
   flutter build web --no-web-resources-cdn
   flutter build apk --release
   cd ..
   ```

4. **Backend** — Dengan Python 3.10+ di PATH, jalankan:

   ```powershell
   powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\Mulai-Monitor.ps1
   ```

   Skrip menyiapkan `.venv`, memasang dependensi yang kurang, membuat `server/data/operator.txt` bila perlu, lalu menjalankan Waitress di seluruh antarmuka pada port 8080. Gunakan jaringan privat tepercaya untuk HTTP lokal. Biarkan terminal terbuka. Untuk port lain, tambahkan `-Port 8081`.
5. **Dashboard** — Buka `http://localhost:8080` dan masukkan token operator dari terminal. Di HP satu jaringan, buka `http://IP-LAPTOP:8080` atau instal `app/build/app/outputs/flutter-apk/app-release.apk` dan isi alamat tersebut di aplikasi. APK lokal menggunakan kunci debug. Bila HP tidak tersambung, periksa IPv4 laptop, isolasi Wi-Fi dan izin TCP 8080 pada profil privat.

Untuk menjalankan manual, pasang `python -m pip install -r requirements.txt` dalam virtual environment, tetapkan `IOT_OPERATOR_TOKEN` ke token acak privat, lalu `python -m server --host 127.0.0.1 --port 8080`. `IOT_MQTT_CONFIG` dan `IOT_DB` dapat menunjuk ke berkas konfigurasi dan database terpisah. Jalankan satu proses backend per database. Kode lama di `firmware/` dan jembatan USB tidak digunakan oleh layanan ini.

## Data dan kendali

- **Ringkasan:** Satu PZEM mengukur total instalasi. Energi kumulatif berasal dari PZEM; energi harian/bulanan mengikuti waktu WIB perangkat. `—` menandai pembacaan tidak tersedia. Waktu penerimaan disimpan dalam UTC dan ditampilkan menurut jam lokal penampil. Umur ditampilkan sebagai rentang atau batas bawah pada pembaruan terakhir, tanpa timer penyegaran.
- **Colokan:** `konfig.saklar` adalah izin pengguna, sedangkan `telemetri.relay` adalah keluaran yang dilaporkan ESP32. Saklar ON bisa berpasangan dengan relay OFF. Tidak ada pengukuran kontak fisik atau daya per colokan. Alarm bersifat global; perincian colokan berasal dari pesan kejadian.
- **Riwayat:** Grafik daya total dan energi kumulatif untuk 1, 6 atau 24 jam, dengan maksimal 100 kejadian terbaru pada rentang itu. Sampel dan kejadian disimpan di tabel baru `mqtt_log` sesuai host, port, dan ID. Database bawaan `server/data/monitor.sqlite3`; tabel HTTP/USB lama tidak dibaca atau dihapus. Penulisan berlangsung berurutan di thread terpisah. Jika penyimpanan gagal atau antrean 2.048 entri penuh, server mencatat kesalahan dan pemantauan langsung tetap berjalan. Firmware tidak memulihkan kejadian yang hilang saat MQTT terputus.
- **Pengaturan:** ESP32 menentukan pemutusan/pemulihan, proteksi suhu dan buzzer. Prioritas lebih besar lebih penting. Bisu tidak meniadakan alarm panas dan dapat berubah saat restart.

### Antarmuka

Semua `/api/` memerlukan `Authorization: Bearer <token operator>`.

| Endpoint | Perilaku |
| --- | --- |
| `GET /api/state` | Snapshot saat masuk. |
| `GET /api/state/stream` | SSE: snapshot awal lalu pembaruan langsung. Maksimum 8 penampil. Heartbeat saat idle; nonaktifkan buffering jika memakai proxy. |
| `GET /api/history?hours=1` | Sampel dan kejadian untuk 1/6/24 jam. Grafik kemudian diperbarui lewat SSE. |
| `POST /api/commands` | JSON seperti `{"target":"prio/3","value":7}`. HTTP 202 berarti menunggu konfirmasi. |

Paho memakai client ID `flask-…` tersendiri dan berlangganan ulang setelah reconnect. Topik masuk di bawah `terminalpintar/<device_id>/` adalah `status` dan `konfig` (retained), `telemetri` dan `event` (non-retained). Konfigurasi dan `online` saja belum cukup: kontrol juga memerlukan broker tersambung dan telemetri baru berumur kurang dari 6 detik.

Perintah diterbitkan ke `set/<target>` sebagai angka polos, QoS 0, `retain=false`. Target yang diizinkan: `batas` 50–2000 W, `trip` 40–80 °C, `saklar/1`…`saklar/4` 0/1, `prio/1`…`prio/4` 1–9, `mute` 0/1. Satu permintaan aktif per target, batas waktu 10 detik. Hanya publikasi `konfig` baru yang cocok setelah pengiriman dapat mengonfirmasi nilai. Tanpa ID ACK, kecocokan tidak membuktikan siapa pengirimnya. Lihat telemetri berikutnya untuk keluaran relay. Tidak ada pengiriman ulang setelah koneksi putus.

### Acuan perangkat

Relay aktif HIGH untuk colokan 1–4: GPIO 25/26/27/33. Empat DS18B20 berbagi GPIO 4; indeks 0–3 mengikuti pengurutan alamat 1-Wire. UART2 PZEM: RX 16, TX 17. Buzzer aktif HIGH GPIO 23, LED Wi-Fi GPIO 2. Firmware melakukan proteksi sekitar setiap 1 detik dan menerbitkan telemetri sekitar setiap 2 detik. Event dan konfigurasi dikirim terpisah. Interval ini berbeda dari latensi tampilan maupun waktu tindakan relay.

## Verifikasi lokal tanpa perangkat

Gunakan Mosquitto 2.x yang tersedia di PATH atau tetapkan `MOSQUITTO_BIN` ke lokasi executable. Dari root proyek dengan environment Python aktif:

```powershell
python -m pip install -r requirements.txt
python -m unittest discover -s tests -v
# Untuk verifikasi Web setelah build:
python -m pip install playwright
python -m playwright install chromium
$env:PYTHONPATH = '.'
python tests\verify_web.py
```

`tests/mqtt_lab.py` menjalankan Mosquitto sendiri di `127.0.0.1` pada port sementara, dengan ID `lab-…` acak dan database sementara. Konfigurasi backend pengguna tidak dipakai. Tanpa Mosquitto, uji integrasi broker ditandai *skipped*. Untuk menjalankan broker mandiri khusus lokal, gunakan `mosquitto -p 18883` dalam mode loopback Mosquitto 2.x, lalu arahkan **konfigurasi terpisah** dan penerbit lokal ke port itu dengan ID unik serta `IOT_DB` tersendiri. Broker saja tidak menghasilkan telemetri.

Hasil pengukuran dan pemeriksaan fisik yang tersisa: [VERIFIKASI.md](VERIFIKASI.md).
