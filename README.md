<div align="center">
  <a name="atas"></a>
  <img src="docs/images/bolt.png" width="72" height="72" alt="Logo Monitor Listrik" />
  <h1>Monitor Listrik</h1>
  <p><strong>Terminal pintar empat colokan berbasis ESP32</strong></p>
  <p>Pantau daya total, kenali colokan yang panas, dan kelola biaya listrik dari Web atau Android.</p>
  <p>
    <a href="terminal_pintar/terminal_pintar.ino"><img src="https://img.shields.io/badge/ESP32-BB3032?style=for-the-badge&amp;logo=espressif&amp;logoColor=white" alt="ESP32" /></a>
    <a href="server/mqtt.py"><img src="https://img.shields.io/badge/MQTT%20%2B%20TLS-660066?style=for-the-badge&amp;logo=mqtt&amp;logoColor=white" alt="MQTT dengan TLS" /></a>
    <a href="requirements.txt"><img src="https://img.shields.io/badge/Python%203.10%2B-306998?style=for-the-badge&amp;logo=python&amp;logoColor=white" alt="Python 3.10+" /></a>
    <a href="server/monitor.py"><img src="https://img.shields.io/badge/SQLite-084061?style=for-the-badge&amp;logo=sqlite&amp;logoColor=white" alt="SQLite" /></a>
    <a href="app/lib/"><img src="https://img.shields.io/badge/Flutter-0267A6?style=for-the-badge&amp;logo=flutter&amp;logoColor=white" alt="Flutter" /></a>
  </p>
  <p><strong>Tugas Besar Internet of Things · Telkom University</strong></p>
  <p>
    <a href="#fitur-utama">Fitur</a> ·
    <a href="#cara-kerja">Cara kerja</a> ·
    <a href="#mulai-cepat">Mulai cepat</a> ·
    <a href="#demo-tanpa-esp32">Demo</a> ·
    <a href="context.md#pemetaan-pin-esp32">Pin ESP32</a> ·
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

Lihat [logika proteksi dan kode alarm](context.md#cara-kerja-proteksi) serta [implementasi prioritas](terminal_pintar/prioritas.h).

</details>

## Mulai cepat

Jalankan dari **PowerShell di Windows**. Siapkan Git, Python 3.10+ dan Flutter. Untuk Android, siapkan juga JDK dan Android SDK.

```powershell
git clone https://github.com/achrfi/Monitor-Listrik.git
cd Monitor-Listrik
python -m venv .venv
.\.venv\Scripts\python.exe -m pip install -r requirements.txt
cd app
flutter pub get
flutter build web --no-web-resources-cdn
flutter build apk --release
cd ..
```

Jika hanya memakai Web, lewati perintah build APK. Hasil build tersedia di `app\build\web\` dan `app\build\app\outputs\flutter-apk\app-release.apk`. APK lokal memakai kunci debug. Lihat [panduan instalasi](PANDUAN.md#instalasi-dan-build) untuk rincian.

### Demo tanpa ESP32

Siapkan Mosquitto 2.x di `PATH` atau tentukan lokasi `mosquitto.exe` melalui `MOSQUITTO_BIN`. Buat emulator Android bernama `Monitor_Listrik` dengan layar 1080 × 2280. Setelah APK tersedia, jalankan:

```powershell
.\Demo-Skenario.cmd
```

| Pilihan | Skenario |
| :---: | --- |
| `6` | Demo otomatis dari peringatan daya, suhu tinggi, hingga biaya prabayar. |
| `14` | Demo anggaran Rp150.000: indikator 75%, prediksi berlebih, lalu peringatan 90% dan 100%. |
| `5` / `0` | Kembali ke kondisi normal / keluar dari lab. |

Demo memakai broker lokal dan SQLite sementara. Skrip menghapus data aplikasi pada **emulator uji**, lalu masuk otomatis ke lab. Emulator biasa di port `5564` dikecualikan. [Lihat semua pilihan demo →](PANDUAN.md#menu-demo)

### Menghubungkan ESP32 asli

> [!WARNING]
> Lepaskan sumber PLN dan seluruh beban sebelum mengunggah firmware. Relay dapat aktif otomatis setelah ESP32 menyala. Prototipe ini tidak menggantikan pengaman instalasi listrik.

1. Cocokkan [pin dan posisi sensor](context.md#pemetaan-pin-esp32) dengan perangkat. Gunakan [sketch ESP32](terminal_pintar/terminal_pintar.ino) dan Wi-Fi 2,4 GHz.
2. [Siapkan broker privat dan konfigurasi lokal](PANDUAN.md#3-hubungkan-perangkat-asli). Gunakan ID perangkat yang sama, akun terpisah untuk Flask dan ESP32, serta TLS dengan sertifikat terverifikasi. Kredensial dan kunci privat harus tetap di luar Git.
3. Untuk Mosquitto portabel yang sudah dikonfigurasi, jalankan `.\Mulai-Privat.cmd -LocalOnly`. Jika broker sudah berjalan, gunakan `.\Mulai-Monitor.cmd -LocalOnly`.
4. Buka [dashboard lokal](http://127.0.0.1:8080/) dan masuk dengan token operator dari `server\data\operator.txt`. Periksa koneksi broker, status ESP32 dan waktu pembaruan.

Untuk akses HP, hentikan dashboard dengan `Ctrl+C`, lalu jalankan kembali tanpa `-LocalOnly` di jaringan tepercaya. Ikuti [panduan HTTPS untuk HP](docs/referensi.md#https-untuk-hp). HTTP melalui LAN mengirim token tanpa enkripsi.

## Struktur proyek

| Lokasi | Peran | Mulai dari |
| --- | --- | --- |
| [terminal_pintar/](terminal_pintar/) | Firmware Arduino ESP32, sensor dan proteksi | [Sketch](terminal_pintar/terminal_pintar.ino) · [Validasi PZEM](terminal_pintar/validasi_pzem.h) |
| [server/](server/) | Flask, MQTT, SSE, riwayat SQLite dan biaya | [API](server/app.py) · [Pemantauan](server/monitor.py) · [Biaya](server/billing.py) |
| [app/](app/) | Flutter Web dan Android, notifikasi Kotlin | [Navigasi](app/lib/main.dart) · [Grafik](app/lib/history.dart) · [Alarm](app/lib/mobile_alarms.dart) |
| [tools/](tools/) | Otomatisasi emulator dan pengaturan Wi-Fi lewat USB | [Demo](tools/demo_skenario.py) · [Wi-Fi](tools/wifi_esp32.py) |
| [tests/](tests/) | Lab MQTT, tes backend, Web dan logika firmware | [Lab](tests/mqtt_lab.py) · [Tes Web](tests/verify_web.py) |

## Pengujian

Jalankan dari folder proyek. Tes USB memerlukan Tkinter dan pySerial. Tes integrasi MQTT menggunakan Mosquitto lokal dan dapat berstatus `skipped` jika executable tidak ditemukan.

```powershell
.\.venv\Scripts\python.exe -m pip install pyserial
.\.venv\Scripts\python.exe -m unittest discover -s tests -v
cd app
dart analyze lib test
dart test/hazards_check.dart
dart test/costs_check.dart
dart test/series_check.dart
cd ..
```

Lihat [pengujian Web dan firmware](docs/referensi.md#verifikasi-lokal-tanpa-perangkat). Demo memeriksa respons aplikasi terhadap data sintetis. Akurasi sensor, posisi probe, isolasi dan kerja kontak relay perlu diperiksa pada perangkat fisik.

## Dokumentasi

- **[Konteks proyek](context.md)** — latar belakang, tujuan, perangkat keras, GPIO dan kode alarm.
- **[Panduan Windows](PANDUAN.md)** — skrip, [reset token operator](PANDUAN.md#reset-token-operator), emulator dan [pemecahan masalah](PANDUAN.md#pemecahan-masalah).
- **[Referensi teknis](docs/referensi.md)** — autentikasi, HTTPS, Wi-Fi, [API dan topik MQTT](docs/referensi.md#antarmuka).

---

<div align="center">
  <a href="https://github.com/achrfi/Monitor-Listrik/graphs/contributors">Kontributor</a> ·
  <a href="https://github.com/achrfi/Monitor-Listrik/issues">Laporkan masalah</a> ·
  <a href="#atas">Kembali ke atas ↑</a>
</div>
