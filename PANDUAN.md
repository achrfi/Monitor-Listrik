# Monitor Listrik — teknologi, skrip, dan perintah

Panduan ini memakai **PowerShell di Windows**. Mulai dari folder proyek yang berisi `Mulai-Privat.cmd` dan `README.md`. Perintah `.cmd` juga bisa dijalankan dari Command Prompt. Pilih perintah sesuai kebutuhan; setiap baris pada tabel adalah pilihan terpisah.

**Isi:** [Mulai](#mulai) · [Reset token](#reset-token-operator) · [Teknologi](#teknologi-dan-alur-data) · [Instalasi](#instalasi-dan-build) · [Emulator dan demo](#emulator-dan-demo) · [Biaya](#biaya-listrik) · [Wi-Fi](#wi-fi-esp32) · [API](#api-dan-mqtt) · [Pengujian](#pengujian) · [Pemecahan masalah](#pemecahan-masalah)

## Mulai

Jika laptop sudah dikonfigurasi, jalankan **`.\Mulai-Privat.cmd`** untuk memantau ESP32 atau **`.\Demo-Skenario.cmd`** untuk presentasi tanpa perangkat fisik. Untuk laptop baru, ikuti [instalasi dan build](#instalasi-dan-build) dulu.

| Kebutuhan | Perintah | Yang dilakukan skrip |
| --- | --- | --- |
| Menyalakan sistem privat | `.\Mulai-Privat.cmd` | Memeriksa konfigurasi TLS, menjalankan Mosquitto portabel bila perlu, lalu membuka layanan dashboard. |
| Broker sudah berjalan | `.\Mulai-Monitor.cmd` | Menyiapkan lingkungan Python dan token bila perlu, lalu menjalankan backend dan menyajikan Web. |
| Membatasi dashboard ke laptop | `.\Mulai-Privat.cmd -LocalOnly` | Membatasi HTTP dan HTTPS ke loopback. Broker tetap tersedia bagi ESP32 sesuai konfigurasi MQTT. |
| Memakai port HTTP lain | `.\Mulai-Privat.cmd -Port 8081` | Mengubah port dashboard. HTTPS otomatis hanya tersedia saat port HTTP `8080`. |
| Membuka aplikasi Android biasa | `.\Mulai-Emulator.cmd` | Menjalankan emulator dan membuka APK. Server dijalankan terpisah. |
| Demo tanpa ESP32 | `.\Demo-Skenario.cmd` | Menyalakan lab sementara, memasang APK dan login otomatis. Pilih `6` untuk demo lengkap atau `14` untuk biaya. |
| Mengatur Wi-Fi lewat USB | `.\Atur-WiFi.cmd` | Membuka aplikasi pengaturan di `COM7`. |

**Setelah server aktif:**

1. Biarkan terminal server terbuka. Buka alamat sesuai perangkat di bawah.
2. Masuk dengan token operator. Pada instalasi standar, buka `server\data\operator.txt` secara privat melalui File Explorer. Jangan tampilkan isinya di terminal atau saat berbagi layar.
3. Di **Ringkasan**, periksa **Broker terhubung**, **ESP32 online**, dan waktu pembaruan terakhir. Halaman login yang terbuka hanya membuktikan layanan Web sudah berjalan.

| Perangkat | Alamat dashboard |
| --- | --- |
| Browser laptop | `http://127.0.0.1:8080/` |
| Emulator Android biasa | `http://10.0.2.2:8080` — `10.0.2.2` mengarah ke laptop dari dalam emulator. |
| HP di Wi-Fi yang sama | Utamakan URL HTTPS yang dicetak peluncur, misalnya `https://nama-laptop.local:18443/`. Gunakan nama dan port aktual. |

Secara bawaan dashboard menerima koneksi LAN. **HTTP lewat LAN mengirim token tanpa enkripsi.** Gunakan jaringan tepercaya dan ikuti [pemasangan CA untuk HP](docs/referensi.md#https-untuk-hp). Jangan lewati peringatan sertifikat. TLS untuk MQTT hanya melindungi jalur broker.

**Berhenti atau ganti mode:** tekan `Ctrl+C` di terminal yang menjalankan dashboard. Mosquitto yang dijalankan terpisah tetap aktif. Jalankan ulang dengan opsi yang diinginkan. Jika dashboard masih berjalan di port yang sama, peluncur menampilkan alamat aktif dan mempertahankan mode aksesnya. Gunakan satu proses backend per database.

## Reset token operator

Token operator adalah kunci login Web dan APK. Jika hanya lupa token, buka berkas lokal secara privat. Jika token bocor atau akses lama perlu dicabut, **jalankan satu kali** di PowerShell kedua dari folder proyek:

```powershell
.\Mulai-Privat.cmd -GantiToken
```

Tunggu pesan **“Token baru sudah dibuat. Silakan masuk ulang.”** Buka ulang `server\data\operator.txt` agar editor membaca nilai terbaru. Pilih **Keluar** di setiap Web dan APK, lalu masuk dengan token baru.

| Kondisi | Perintah atau tindakan pengganti |
| --- | --- |
| Broker sudah aktif dan cukup menjalankan peluncur dashboard | `.\Mulai-Monitor.cmd -GantiToken` |
| Dashboard memakai HTTP `8081` | `.\Mulai-Privat.cmd -Port 8081 -GantiToken` |
| Ingin tetap khusus laptop, termasuk jika server sedang mati | `.\Mulai-Privat.cmd -LocalOnly -GantiToken` |
| Token berasal dari `IOT_OPERATOR_TOKEN` | Ganti nilainya di sumber konfigurasi privat, hentikan server, lalu jalankan kembali dari lingkungan yang sudah diperbarui. `-GantiToken` ditolak jika variabel ini aktif. |

Setiap pemanggilan `-GantiToken` menghasilkan token berbeda. Jika server belum aktif, peluncur juga menjalankannya. Untuk penggunaan harian, **hilangkan `-GantiToken`** agar token tetap sama.

**Cara memastikan reset berhasil:** permintaan API dengan token lama mendapat `401`. Koneksi data lama berhenti saat pesan berikutnya atau saat pemeriksaan berkala, sekitar tiga detik jika tidak ada data. Setelah masuk ulang, Ringkasan dapat dibuka kembali. Reset ini mempertahankan riwayat SQLite, anggaran, pembelian listrik, akun MQTT, serta Wi-Fi ESP32.

Untuk memeriksa waktu perubahan berkas tanpa mencetak token:

```powershell
Get-Item .\server\data\operator.txt | Select-Object Name, LastWriteTime
```

**Token listrik PLN** diisi melalui meter PLN. Di aplikasi, buka **Biaya → Catat isi ulang** dan masukkan nominal serta kWh dari struk. Aplikasi tidak meminta kode token PLN.

## Teknologi dan alur data

```text
PZEM-004T + 4 sensor suhu → ESP32 ↔ Mosquitto privat ↔ Python/Flask ↔ Flutter Web / Android
                           ↓          MQTT + TLS          ↕          HTTP(S) + SSE
                     relay dan buzzer                   SQLite
```

| Komponen | Peran dalam proyek | Kode acuan |
| --- | --- | --- |
| ESP32, Arduino C++ | Membaca sensor, menerapkan batas daya, suhu dan prioritas, serta mengendalikan empat relay dan buzzer. | [Sketch utama](terminal_pintar/terminal_pintar.ino), [prioritas](terminal_pintar/prioritas.h) |
| PZEM-004T v3, DS18B20 | Satu PZEM mengukur listrik total terminal melalui UART. Empat probe suhu berbagi jalur 1-Wire. | [Validasi PZEM](terminal_pintar/validasi_pzem.h), [energi bulanan](terminal_pintar/energi_bulanan.h) |
| MQTT, Mosquitto, PubSubClient, Paho | Mosquitto meneruskan pesan. ESP32 memakai PubSubClient, Python memakai Paho. Kedua sisi memakai akun terpisah dan TLS terverifikasi pada broker privat. | [Koneksi MQTT](server/mqtt.py), [validasi pesan](server/protocol.py) |
| Python, Flask, Waitress | Melayani Web dan API, memeriksa token operator dan meneruskan kendali yang diizinkan. | [Peluncuran server](server/__main__.py), [API](server/app.py), [HTTPS](server/https.py) |
| SSE (*Server-Sent Events*) | Server mengirim keadaan awal dan perubahan berikutnya melalui satu koneksi. Dashboard tidak perlu meminta data berulang kali. | [Status dan riwayat](server/monitor.py), [klien Flutter](app/lib/api.dart) |
| SQLite | Menyimpan sampel, kejadian, tarif, anggaran dan pembelian per sumber perangkat. | [Perhitungan biaya](server/billing.py) |
| Flutter, Dart, Kotlin | Flutter menampilkan Web dan APK. Layanan Android menangani notifikasi pemantauan, bahaya dan anggaran. | [Navigasi](app/lib/main.dart), [biaya](app/lib/billing.dart), [alarm Android](app/android/app/src/main/kotlin/com/monitorlistrik/monitor_listrik/AlarmService.kt) |
| PowerShell, CMD, Python, ADB | Mengelola layanan Windows, emulator, pemasangan APK, demo dan pengaturan USB. | [Peluncur privat](Mulai-Privat.ps1), [dashboard](Mulai-Monitor.ps1), [emulator](Mulai-Emulator.ps1), [alat bantu](tools/) |

ESP32 memeriksa proteksi kira-kira setiap detik dan menerbitkan telemetri sekitar dua detik sekali. **ESP32 menentukan keadaan relay.** Izin saklar ON masih dapat menghasilkan relay OFF ketika proteksi aktif. Saat beban berlebih, angka prioritas terbesar diputus lebih dulu; `1` paling dipertahankan dan `9` paling awal diputus.

Satu PZEM hanya menyediakan **daya dan energi gabungan empat colokan**. Suhu tersedia per colokan. `—` berarti pembacaan tidak tersedia. Jika PZEM bermasalah, jangan mengandalkan proteksi daya atau alarm HP sebagai pengaman listrik.

## Instalasi dan build

### 1. Siapkan alat

- **Backend:** Python 3.10+ dan dependensi di [requirements.txt](requirements.txt). Peluncur dashboard menyiapkan `.venv` bila konfigurasi broker sudah tersedia.
- **Web dan APK:** Flutter dengan Dart sesuai [pubspec.yaml](app/pubspec.yaml). Build Android memerlukan Android SDK dan JDK; proyek menargetkan Java 17.
- **Emulator:** Android Emulator, ADB, dan perangkat virtual (AVD) `Monitor_Listrik`. Demo menggunakan tata letak 1080 × 2280.
- **Perangkat fisik:** Arduino ESP32, PubSubClient, OneWire, DallasTemperature, PZEM004Tv30 dan broker privat yang telah dikonfigurasi. Untuk USB, siapkan Tkinter dan pySerial.

Untuk menyiapkan Python secara manual, misalnya untuk demo tanpa konfigurasi perangkat asli:

```powershell
if (!(Test-Path .\.venv\Scripts\python.exe)) { python -m venv .venv }
.\.venv\Scripts\python.exe -m pip install -r requirements.txt
```

### 2. Buat Web dan APK

```powershell
Push-Location .\app
flutter pub get
flutter analyze
flutter build web --no-web-resources-cdn
flutter build apk --release
Pop-Location
```

| Hasil | Lokasi | Kapan perlu dibuat ulang |
| --- | --- | --- |
| Dashboard Web | `app\build\web\index.html` dan berkas pendukung | Setelah mengubah tampilan atau logika Flutter Web. Muat ulang browser setelah build. |
| APK lokal | `app\build\app\outputs\flutter-apk\app-release.apk` | Setelah mengubah Flutter atau kode Android. Jalankan kembali peluncur emulator setelah build. APK lokal memakai kunci debug. |

Jika hanya perlu demo, lanjut ke [emulator dan demo](#emulator-dan-demo). Demo memerlukan APK dan executable Mosquitto, tetapi bisa berjalan tanpa konfigurasi broker produksi.

### 3. Hubungkan perangkat asli

Lewati langkah ini jika laptop sudah dikonfigurasi. Untuk instalasi baru, buat salinan berkas contoh tanpa menimpa konfigurasi yang ada:

```powershell
New-Item -ItemType Directory -Force .\server\data | Out-Null
if (!(Test-Path .\server\data\mqtt.json)) {
    Copy-Item .\server\mqtt.example.json .\server\data\mqtt.json
}
if (!(Test-Path .\terminal_pintar\mqtt_local.h)) {
    Copy-Item .\terminal_pintar\mqtt_local.example.h .\terminal_pintar\mqtt_local.h
}
```

**Berkas contoh belum siap dipakai.** Lengkapi secara privat sebelum menjalankan sistem:

| Lokasi | Isi dan fungsi |
| --- | --- |
| `server\data\mqtt.json` | Untuk `Mulai-Privat.cmd`, gunakan `host` bernilai `127.0.0.1`, port broker TLS (instalasi ini `18883`), `tls: true`, `ca_file` yang valid, ID perangkat dan akun khusus Flask. |
| `terminal_pintar\mqtt_local.h` | Gunakan ID perangkat yang sama, MAC unik, nama broker sesuai sertifikat, port TLS, akun khusus ESP32 dan CA publik. |
| `%LOCALAPPDATA%\MonitorListrik\` | Peluncur privat mengharapkan `mosquitto\mosquitto.exe` dan `private\broker.conf`. Siapkan broker, sertifikat, akun dan izin topik secara terpisah. |
| `server\data\monitor.sqlite3` | Database bawaan. `IOT_DB` dapat menunjuk database lain. Hindari menjalankan dua penulis untuk berkas yang sama. |
| `server\data\operator.txt` | Dibuat otomatis oleh peluncur bila belum ada dan `IOT_OPERATOR_TOKEN` tidak dipakai. |

Sertifikat broker perlu mencakup IP loopback untuk Flask dan nama host yang dipakai ESP32. Jika menggunakan broker privat eksternal, arahkan `IOT_MQTT_CONFIG` ke konfigurasi yang sesuai lalu gunakan `Mulai-Monitor.cmd`. `Mulai-Privat.cmd` selalu memilih `server\data\mqtt.json`.

Gunakan [sketch aktif](terminal_pintar/terminal_pintar.ino) untuk firmware. Folder `firmware/` dan `tools/usb_bridge.py` merupakan jalur lama. **Sebelum upload, cabut seluruh beban dan sumber PLN. Sisakan USB saja.** Upload me-reset board dan relay dapat aktif otomatis setelah penyalaan.

Simpan token, sandi, akun broker dan kunci privat di lokasi lokal yang sesuai. Jangan masukkan ke Flutter, Git, tangkapan layar, atau log.

## Emulator dan demo

| Perintah | Perilaku |
| --- | --- |
| `.\Mulai-Emulator.cmd` | Menjalankan `emulator-5564`, membandingkan SHA-256 APK lokal dan terpasang, lalu memasang APK bila belum ada atau berbeda. |
| `.\Mulai-Emulator.cmd -EmulatorOnly` | Membuka Android saja. |
| `.\Mulai-Emulator.cmd -UpdateApk` | Memaksa pemasangan ulang APK lokal tanpa menghapus data aplikasi. |
| `.\Demo-Skenario.cmd` | Memakai `5562` atau port alternatif selain `5564`. Menyiapkan login, broker MQTT loopback dan SQLite sementara lewat [skrip demo](tools/demo_skenario.py) dan [lab](tests/mqtt_lab.py). |

**Emulator biasa bisa mengendalikan perangkat nyata** setelah login ke server asli. **Demo menghapus data aplikasi pada emulator uji** dan memakai telemetri sintetis. Jangan simpan sesi penting di `5562`. Jika emulator biasa aktif, peluncur dapat memakai profil `Monitor_Listrik_Demo` untuk jendela demo baru.

### Menu demo

| Pilihan | Yang ditampilkan |
| --- | --- |
| `1` / `2` | Daya 810 W (90%) atau 990 W (berlebih) dari batas 900 W. |
| `3` / `4` | Suhu 49,5 °C tanpa alarm, atau 58 °C dan 62 °C dengan alarm dan relay simulasi colokan 3–4 OFF. |
| `5` | Kembali normal: 330 W, suhu normal, awal bulan tanpa peringatan biaya. |
| `6` | Demo lengkap otomatis: daya → suhu → biaya prabayar. |
| `7` / `8` | Buka atau tutup panel notifikasi Android. |
| `9` | Simpan tangkapan layar dan log notifikasi serta getaran di `logs\demo-skenario\<waktu>\`. |
| `10` | Rp112.500 (75%): indikator kuning saja. |
| `11` | Terpakai Rp130.500, prediksi akhir bulan Rp157.500: **Prediksi melebihi anggaran**. |
| `12` | Rp135.000 (90%): **Anggaran hampir habis**. |
| `13` | Rp150.000 (100%): **Batas anggaran tercapai**. |
| `14` | Demo biaya prabayar otomatis, termasuk panel notifikasi dan tangkapan layar. |
| `0` | Keluar dan hentikan lab. |

**Contoh presentasi singkat:** pilih `11`, lalu `7` untuk menunjukkan peringatan prediksi. Tutup panel dengan `8`, pilih `13` untuk memperlihatkan kondisi saat anggaran benar-benar tercapai, lalu `5` untuk kembali normal. Biarkan emulator di halaman utama aplikasi tanpa dialog selama perpindahan tab otomatis.

## Biaya listrik

Buka **Biaya** di HP atau **Manajemen Listrik** di layar lebar, lalu pilih **Atur biaya**. Masukkan anggaran dalam rupiah tanpa pemisah ribuan. Kosongkan anggaran untuk mematikan peringatan biaya.

- **Pascabayar:** masukkan tarif Rp/kWh. Contoh: `90 kWh × Rp1.500/kWh = Rp135.000`.
- **Prabayar:** segera setelah isi ulang, pilih **Catat isi ulang** saat ESP32 siap dan PZEM terbaca. Contoh: `Rp150.000 ÷ 100 kWh = Rp1.500/kWh`. Server menyimpan angka energi kumulatif saat pencatatan sebagai patokan.
- **Prediksi:** mulai tanggal 4, server memakai rata-rata hari yang telah selesai. Perkiraan untuk hari ini minimal sebesar konsumsi yang sudah terukur. Mengubah tarif atau mencatat pembelian baru menghitung ulang estimasi periode berjalan.

Persentase sejak isi ulang membandingkan konsumsi terminal dengan kWh pembelian terakhir. Nilainya bisa lebih dari 100%. Aplikasi tidak membaca saldo PLN seluruh rumah. Jika angka kumulatif PZEM turun, perbandingan sejak isi ulang berhenti hingga pencatatan berikutnya.

Web menampilkan peringatan di layar. APK menggunakan kanal **Anggaran listrik terminal** sekali per kondisi dalam sesi untuk bulan dan anggaran yang sama. Peringatan biaya tidak mengubah relay atau buzzer. Alarm bahaya daya dan suhu menggunakan kanal tersendiri.

## Wi-Fi ESP32

**Saat online:** buka **Pengaturan → Wi-Fi ESP32 → Tambah jaringan** melalui loopback laptop atau HTTPS terverifikasi. Gunakan Wi-Fi 2,4 GHz. **Simpan** menambahkan jaringan; **Pakai** memindahkan koneksi ESP32 dan dapat memutus telemetri sementara. Saat pindah, sambungkan juga laptop dan HP ke jaringan tujuan.

**Saat offline atau perlu mengganti sandi:** hubungkan USB dan tutup Serial Monitor. Pasang pySerial bila belum ada, lalu cari port yang terdeteksi:

```powershell
.\.venv\Scripts\python.exe -m pip install pyserial
.\.venv\Scripts\python.exe -m serial.tools.list_ports
```

Untuk `COM7`, jalankan `.\Atur-WiFi.cmd`. Jika hasilnya misalnya `COM5`, gunakan:

```powershell
.\.venv\Scripts\pythonw.exe .\tools\wifi_esp32.py --port COM5
```

Pilih **Cek Wi-Fi ESP32** untuk membaca status tanpa pindah jaringan. Gunakan formulir untuk memasukkan sandi. Jika perlu memeriksa firmware, tutup aplikasi USB lalu buka Serial Monitor pada **115200 baud**, akhiran **Newline**. Ketik satu per satu di Serial Monitor:

| Perintah baca | Informasi |
| --- | --- |
| `wifi status` | Koneksi aktif, IP, kekuatan sinyal dan prioritas. |
| `wifi list` | Daftar jaringan tersimpan. |
| `mqtt` | Status koneksi broker dan awalan topik perangkat. |

## API dan MQTT

Semua rute `/api/` memerlukan token operator pada header `Authorization` dengan skema `Bearer`. Gunakan aplikasi untuk mengirim perintah agar token tidak masuk riwayat terminal.

| Metode dan rute | Fungsi |
| --- | --- |
| `GET /api/state` | Keadaan perangkat saat ini. |
| `GET /api/state/stream` | Pembaruan SSE, maksimal delapan penampil bersamaan. |
| `GET /api/history?hours=1` | Riwayat untuk `1`, `6`, atau `24` jam. |
| `POST /api/billing` | Menyimpan mode, tarif dan anggaran. |
| `GET /api/billing/purchases` · `POST /api/billing/purchases` | Membaca riwayat atau mencatat pembelian. Perubahan biaya memakai `revision` untuk mencegah penulisan dari data lama. |
| `POST /api/commands` | Mengirim perubahan batas daya, suhu, saklar, prioritas atau buzzer. |
| `POST /api/wifi` · `POST /api/wifi/networks` | Memilih jaringan tersimpan atau menambahkan jaringan. |

Topik MQTT berawalan `terminalpintar/<device_id>/`. Broker menyimpan pesan terakhir `status` dan `konfig`. Pesan `telemetri` dan `event` dikirim tanpa penyimpanan tersebut. Kendali listrik memakai bilangan bulat pada target `set/` yang diizinkan, QoS 0 dan `retain=false`.

**HTTP `202` berarti perintah masih menunggu konfirmasi.** Periksa konfigurasi terbaru dan keluaran relay pada telemetri selanjutnya. Sistem tidak mengirim ulang perintah lama setelah koneksi terputus. Lihat [kontrak pesan dan batas nilai](docs/referensi.md#antarmuka).

## Pengujian

Jalankan dari folder proyek setelah menyiapkan `.venv`, pySerial dan Tkinter. Jika Mosquitto sudah ada di `PATH`, lewati baris pertama. Tanpa Mosquitto, sebagian tes integrasi dapat berstatus `skipped`.

```powershell
$env:MOSQUITTO_BIN = "$env:LOCALAPPDATA\MonitorListrik\mosquitto\mosquitto.exe"
.\.venv\Scripts\python.exe -m unittest discover -s tests -v
```

Untuk memeriksa khusus rotasi token dengan berkas sementara tanpa mengganti token asli:

```powershell
.\.venv\Scripts\python.exe -m unittest discover -s tests -p "test_api.py" -k rotat -v
```

Untuk memeriksa kode Dart, perhitungan biaya, ambang alarm dan jeda grafik:

```powershell
Push-Location .\app
dart analyze lib test
dart test/costs_check.dart
dart test/hazards_check.dart
dart test/series_check.dart
Pop-Location
```

Lihat [verifikasi lokal](docs/referensi.md#verifikasi-lokal-tanpa-perangkat) untuk pengujian Web dengan Playwright dan logika firmware dengan C++.

## Pemecahan masalah

| Gejala | Pemeriksaan pertama |
| --- | --- |
| Login ditolak (`401`) | Pastikan alamat server benar, buka ulang berkas token terbaru dan masuk ulang. Periksa sumber token sebelum melakukan reset lagi. |
| Tidak bisa mengakses dari HP | Pastikan laptop dan HP satu jaringan, peluncur tidak memakai `-LocalOnly`, lalu gunakan alamat terkini yang dicetak peluncur. |
| HTTPS `8443` gagal atau `WinError 10013` | Dengan sertifikat dan kunci dashboard tersedia, peluncur mencoba `18443`, `28443`, lalu `38443`. Jalankan kembali peluncur tanpa `-GantiToken` untuk melihat port aktif. |
| Halaman utama `503` | Periksa `app\build\web\index.html`. Jika belum ada, buat ulang Web. Jika hanya aliran SSE yang `503`, periksa jumlah penampil. |
| Broker terhubung tetapi kontrol terkunci | Periksa ESP32 online, konfigurasi terkini, telemetri berumur kurang dari enam detik dan proses Wi-Fi yang masih berlangsung. |
| Broker privat gagal mulai | Periksa `server\data\mqtt.json`, CA, dan `broker-error.log` di `%LOCALAPPDATA%\MonitorListrik\private\`. Jangan bagikan isi konfigurasi. |
| APK belum berubah | Build ulang APK dari `app`, lalu jalankan `.\Mulai-Emulator.cmd -UpdateApk`. |
| Demo gagal saat membuka emulator kedua | Tutup emulator biasa setelah menyimpan pekerjaan, lalu ulangi demo. Periksa nama AVD, ukuran layar, RAM dan `emulator.log` pada folder bukti jika tersedia. |
| Port USB ditolak | Tutup aplikasi lain yang memakai port tersebut, lalu cek kembali nomor COM. |
| Peringatan biaya tidak berbunyi seperti alarm | Periksa izin notifikasi dan kanal anggaran. Gunakan menu demo `14` untuk mengulang semua tahap. |
