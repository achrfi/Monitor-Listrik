<div align="center">
  <a name="atas"></a>
  <img src="docs/images/bolt.png" width="72" height="72" alt="Logo Monitor Listrik" />
  <h1>Monitor Listrik</h1>
  <p><strong>Terminal pintar empat colokan berbasis ESP32</strong></p>
  <p>Pantau daya total, kenali colokan yang panas, dan kelola biaya listrik dari Web atau Android.</p>
  <p>
    <a href="firmware/terminal_pintar/terminal_pintar.ino"><img src="https://img.shields.io/badge/ESP32-BB3032?style=for-the-badge&amp;logo=espressif&amp;logoColor=white" alt="ESP32" /></a>
    <a href="web/mqtt.py"><img src="https://img.shields.io/badge/MQTT%20%2B%20TLS-660066?style=for-the-badge&amp;logo=mqtt&amp;logoColor=white" alt="MQTT dengan TLS" /></a>
    <a href="web/requirements.txt"><img src="https://img.shields.io/badge/Python%203.10%2B-306998?style=for-the-badge&amp;logo=python&amp;logoColor=white" alt="Python 3.10+" /></a>
    <a href="web/monitor.py"><img src="https://img.shields.io/badge/SQLite-084061?style=for-the-badge&amp;logo=sqlite&amp;logoColor=white" alt="SQLite" /></a>
    <a href="app/lib/"><img src="https://img.shields.io/badge/Flutter-0267A6?style=for-the-badge&amp;logo=flutter&amp;logoColor=white" alt="Flutter" /></a>
  </p>
  <p><strong>Tugas Besar Internet of Things · Telkom University</strong></p>
  <p>
    <a href="#fitur-utama">Fitur</a> ·
    <a href="#struktur-proyek">Struktur</a> ·
    <a href="#cara-kerja">Cara kerja</a> ·
    <a href="#pin-esp32">Pin ESP32</a> ·
    <a href="#mulai-cepat">Mulai cepat</a> ·
    <a href="#pengujian">Pengujian</a>
  </p>
  <img src="docs/images/dashboard.png" width="100%" alt="Dashboard menampilkan 540 W dari batas 900 W dan empat relay aktif. Tampilan HP memperlihatkan grafik suhu keempat colokan." />
  <p><sub>Ringkasan di laptop dan riwayat suhu di layar HP. Tangkapan layar aplikasi menggunakan data simulasi.</sub></p>
</div>

## Fitur utama

Pada contoh di atas, daya terminal baru mencapai **60% dari batas**. Namun, jika suhu colokan 3 naik ke **58 °C** saat batasnya **55 °C**, ESP32 tetap memutus colokan tersebut. Pengguna bisa melihat colokan yang terdampak dan menelusuri kenaikan suhunya di grafik.

| Kendali colokan | Alarm suhu | Anggaran listrik |
| :---: | :---: | :---: |
| [![Status saklar, relay, dan grafik suhu colokan 1](docs/images/colokan.png)](docs/images/colokan.png) | [![Peringatan suhu 58 °C dan relay colokan 3 mati](docs/images/alarm.png)](docs/images/alarm.png) | [![Biaya terminal Rp135.000 dari anggaran Rp150.000](docs/images/biaya.png)](docs/images/biaya.png) |
| Lihat izin saklar dan status relay secara terpisah. | Kenali colokan yang melewati batas suhu. | Cek biaya bulan ini dan pemakaian sejak isi ulang. |

- **Pemantauan langsung.** Lihat daya, tegangan, arus, frekuensi, faktor daya dan energi. Bandingkan grafik daya, energi dan suhu selama 1, 6 atau 24 jam.
- **Prioritas beban.** Tentukan perangkat yang perlu dipertahankan ketika daya berlebih. ESP32 memutus dan memulihkan colokan secara bertahap.
- **Notifikasi Android.** Peringatan daya dimulai pada 90% dari batas. Alarm daya dan suhu memakai kanal terpisah dari notifikasi anggaran.
- **Prabayar dan pascabayar.** Masukkan tarif atau catat nominal dan kWh dari struk isi ulang. Mulai tanggal 4, aplikasi memperkirakan biaya akhir bulan dan memperingatkan jika prediksi melebihi anggaran.

**Cakupan pengukuran:** satu PZEM mengukur energi gabungan empat colokan. Suhu tersedia per colokan. Estimasi biaya hanya mencakup pemakaian terminal; aplikasi tidak membaca saldo meter PLN.

## Struktur proyek

| Folder | Isi | Mulai dari |
| --- | --- | --- |
| [app/](app/) | Antarmuka Flutter untuk Android dan browser, notifikasi Android dengan Kotlin. | [Kode Flutter](app/lib/main.dart) · [Android](app/android/) · [Halaman Web](app/web/) |
| [web/](web/) | Server Flask, API, koneksi MQTT, pembaruan SSE, SQLite dan perhitungan biaya. | [Server](web/__main__.py) · [API](web/app.py) · [Biaya](web/billing.py) |
| [firmware/](firmware/) | Sketch Arduino untuk ESP32, sensor, relay, buzzer dan koneksi Wi-Fi. | [Sketch](firmware/terminal_pintar/terminal_pintar.ino) · [Prioritas](firmware/terminal_pintar/prioritas.h) · [Validasi PZEM](firmware/terminal_pintar/validasi_pzem.h) |

Android dan Web berbagi kode tampilan di `app/lib/`. Flutter memakai `app/web/` saat membuat versi browser. Server di `web/` menyajikan hasil build dari `app/build/web/` dan menyediakan API yang sama untuk kedua platform.

## Cara kerja

```mermaid
flowchart LR
    P["PZEM-004T v3"] -->|UART2| E["ESP32"]
    T["4 sensor DS18B20"] -->|1-Wire| E
    E --> R["4 relay dan buzzer"]
    E <-->|MQTT + TLS| M["Mosquitto privat"]
    M <-->|MQTT + TLS| F["Python / Flask"]
    F <--> D[("SQLite")]
    F <-->|API dan SSE| A["Flutter Web dan Android"]
```

ESP32 memeriksa proteksi sekitar **setiap detik** dan mengirim telemetri sekitar **setiap dua detik**. Server menyimpan riwayat di SQLite dan mengirim pembaruan melalui Server-Sent Events (SSE). Jika jaringan terputus, proteksi lokal tetap berjalan. Kendali dari aplikasi terkunci saat data berumur enam detik atau lebih.

<details>
<summary><strong>Contoh pemutusan beban dengan batas 900 W</strong></summary>

| Daya total | Respons dengan pengaturan awal |
| --- | --- |
| 810 W | Aplikasi memperingatkan bahwa daya mencapai 90% dari batas. |
| 900 W | Aplikasi menampilkan bahwa batas tercapai. Pemutusan berdasarkan daya memerlukan pembacaan di atas batas. |
| 990 W selama sekitar 3 detik | Jika semua colokan aktif dengan prioritas `[1, 2, 3, 4]`, ESP32 memutus colokan 4 dahulu, lalu mengukur ulang sebelum memutus colokan berikutnya. |
| Kembali di bawah batas | Setelah jeda pemulihan, ESP32 mendahulukan angka prioritas terkecil di antara colokan yang memenuhi syarat. |

Jika angka prioritas sama, ESP32 memutus nomor colokan terbesar lebih dahulu dan menyalakan nomor terkecil lebih dahulu. [Lihat implementasi prioritas](firmware/terminal_pintar/prioritas.h).

</details>

## Pin ESP32

| Komponen | GPIO ESP32 | Fungsi |
| --- | --- | --- |
| Relay colokan 1–4 | `25`, `26`, `27`, `33` | Urut sesuai nomor colokan, aktif `HIGH`. |
| Empat DS18B20 | `4` | Jalur data 1-Wire bersama. Cocokkan urutan alamat probe dengan posisi colokan. |
| PZEM-004T v3 | `16` (RX), `17` (TX) | UART2: RX ESP32 menerima dari TX PZEM, TX ESP32 mengirim ke RX PZEM. |
| Buzzer | `23` | Alarm lokal. |
| LED biru | `2` | Indikator koneksi Wi-Fi. |

> [!WARNING]
> Lepaskan sumber PLN dan seluruh beban sebelum memeriksa rangkaian atau mengunggah firmware. Relay dapat aktif otomatis setelah ESP32 menyala. Jika PZEM gagal, firmware tidak otomatis memutus semua relay. Prototipe ini tidak menggantikan pengaman instalasi listrik.

## Mulai cepat

Jalankan dari **PowerShell di Windows**. Siapkan Git, Python 3.10+ dan Flutter. Untuk Android, siapkan juga JDK dan Android SDK.

```powershell
git clone https://github.com/achrfi/Monitor-Listrik.git
cd Monitor-Listrik
python -m venv .venv
.\.venv\Scripts\python.exe -m pip install -r web\requirements.txt
cd app
flutter pub get
flutter build web --no-web-resources-cdn
flutter build apk --release
cd ..
```

Jika hanya memakai Web, lewati perintah build APK. APK lokal tersedia di `app\build\app\outputs\flutter-apk\app-release.apk` dan menggunakan kunci debug.

### Konfigurasi perangkat dan broker

Siapkan broker Mosquitto privat dengan TLS, sertifikat CA yang dipercaya dan akun terpisah untuk ESP32 serta Flask. Buat berkas lokal dari contoh berikut, lalu lengkapi nilainya sebelum menjalankan sistem.

```powershell
New-Item -ItemType Directory -Force .\web\data | Out-Null
if (!(Test-Path .\web\data\mqtt.json)) {
    Copy-Item .\web\mqtt.example.json .\web\data\mqtt.json
}
if (!(Test-Path .\firmware\terminal_pintar\mqtt_local.h)) {
    Copy-Item .\firmware\terminal_pintar\mqtt_local.example.h .\firmware\terminal_pintar\mqtt_local.h
}
```

1. **Server:** isi `web/data/mqtt.json` dengan host sesuai sertifikat broker, port TLS, ID perangkat, akun Flask dan lokasi CA. Jalur `ca_file` relatif terhadap berkas JSON, atau gunakan jalur absolut.
2. **ESP32:** isi `firmware/terminal_pintar/mqtt_local.h` dengan ID yang sama, nama broker yang dapat dijangkau ESP32, port, akun perangkat, CA publik dan Wi-Fi 2,4 GHz. Gunakan MAC unik jika diperlukan.
3. **Firmware:** buka [terminal_pintar.ino](firmware/terminal_pintar/terminal_pintar.ino) di Arduino IDE dengan dukungan ESP32 dan pustaka PubSubClient, OneWire, DallasTemperature serta PZEM004Tv30. Pastikan waktu NTP tersedia untuk verifikasi sertifikat.

Batasi izin MQTT ke topik `terminalpintar/<device_id>/` milik perangkat. ESP32 menerbitkan `status`, `konfig`, `telemetri` dan `event`. Flask hanya mengirim kendali yang diizinkan ke `set/` dan penambahan jaringan melalui `provision/wifi`. Simpan kredensial, token operator dan kunci privat di luar Git.

### Menjalankan dashboard

Setelah broker aktif, jalankan dari folder utama repositori:

```powershell
.\.venv\Scripts\python.exe .\web\operator_token.py .\web\data\operator.txt
.\.venv\Scripts\python.exe -m web --operator-file .\web\data\operator.txt
```

Buka [dashboard lokal](http://127.0.0.1:8080/). Masuk dengan token dari `web/data/operator.txt` yang dibuka secara privat. Perintah pertama mempertahankan token yang sudah ada. Tambahkan `--rotate` pada perintah tersebut hanya saat perlu mencabut akses lama.

<details>
<summary><strong>Akses dari Android dan instalasi lama</strong></summary>

- **Emulator Android:** gunakan `http://10.0.2.2:8080` untuk mengakses server di laptop.
- **HP fisik:** gunakan jaringan tepercaya dan sertifikat dashboard yang mencakup nama host laptop. Tambahkan `--host 0.0.0.0 --https-port 8443 --cert <sertifikat> --key <kunci>` pada perintah server dengan lokasi berkas yang sesuai. Ini juga membuka HTTP pada LAN. Gunakan URL HTTPS dari HP, percayai hanya CA yang telah diverifikasi dan jangan abaikan peringatan sertifikat.
- **Instalasi lama:** jika data masih di `server/data/`, arahkan `IOT_MQTT_CONFIG` dan `IOT_DB` ke berkas MQTT dan SQLite lama serta `--operator-file` ke token yang sudah digunakan. Jalankan satu server per database. Jika memperbarui sketch, pastikan `mqtt_local.h` berada di folder sketch yang baru.

</details>

## Pengujian

Tes integrasi menggunakan [lab MQTT](web/tests/mqtt_lab.py) dengan broker loopback dan SQLite sementara. Sediakan Mosquitto 2.x di `PATH` atau atur `MOSQUITTO_BIN` agar tes broker tidak dilewati.

```powershell
.\.venv\Scripts\python.exe -m unittest discover -s web/tests -v
cd app
dart analyze lib test
dart test/hazards_check.dart
dart test/costs_check.dart
dart test/series_check.dart
cd ..
```

Untuk [uji antarmuka Web](web/tests/verify_web.py), siapkan Playwright Python dan Chromium, lalu jalankan `.\.venv\Scripts\python.exe -m web.tests.verify_web` setelah build Web. Kompilasi dan jalankan setiap [tes firmware](firmware/tests/) secara terpisah dengan C++11. Akurasi sensor, isolasi dan kerja kontak relay tetap perlu diperiksa pada perangkat fisik.

---

<div align="center">
  <a href="https://github.com/achrfi/Monitor-Listrik/graphs/contributors">Kontributor</a> ·
  <a href="https://github.com/achrfi/Monitor-Listrik/issues">Laporkan masalah</a> ·
  <a href="#atas">Kembali ke atas ↑</a>
</div>
