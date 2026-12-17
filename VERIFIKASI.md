# Verifikasi Monitor Listrik · 17 Desember 2026

Pengujian memakai Mosquitto 2.0.21 di loopback dengan ID acak `lab-…`, penerbit lokal pengganti ESP32, dan SQLite sementara. Tidak ada perintah ke perangkat atau broker produksi. Uji Web memakai Flutter release, Chromium, Flask/Waitress, dan Paho MQTT 2.1.0. Uji APK menggunakan emulator Android API 34 dan Flask lokal lewat ADB reverse.

## Latensi Web

Hasil satu pengujian lengkap `tests/verify_web.py` pada build akhir:

| Telemetri | Penerimaan backend → pembaruan Flutter Web | Target |
| --- | ---: | ---: |
| 111 W | 41,0 ms | ≤300 ms |
| 222 W | 36,9 ms | ≤300 ms |

Selisih waktu penerimaan **355,1 ms**. Kedua nilai muncul terpisah. Titik awal ialah waktu masuk callback backend sebelum validasi. Playwright mengamati teks daya pada pohon semantik Flutter, lalu mencatat waktu setelah dua `requestAnimationFrame` di Chromium pada host yang sama. Ini ukuran pembaruan UI lokal, bukan pengukuran optik layar atau jaminan latensi jaringan. Waktu sebelum pesan mencapai backend tidak dihitung.

Pada sketch acuan, publikasi telemetri berjarak sekitar **2 detik**, sementara siklus proteksi sekitar **1 detik**. Waktu dari permintaan hingga kontak relay fisik berubah **belum diukur**. Konfirmasi konfigurasi juga bukan bukti posisi kontak.

## Hasil

| Pemeriksaan | Hasil |
| --- | --- |
| `python -m unittest discover -s tests -v` | 8/8 lulus, termasuk Mosquitto lokal, tanpa skip. |
| `ruff check --target-version py310 --no-cache server tests` | Lulus. |
| `flutter analyze --no-pub` | Tidak ada masalah. |
| `flutter build web --no-pub --no-web-resources-cdn` | Berhasil, `app/build/web`. |
| `flutter build apk --release --no-pub` | Berhasil, `app/build/app/outputs/flutter-apk/app-release.apk` (47,9 MB). |
| Web | Login, empat halaman, lebar 320/390/768/1280, pengaturan, timeout, koneksi ulang, logout tanpa galat halaman. |
| Android | Instal APK, login, tanpa data, alarm, putus dan sambung ulang SSE, saklar menunggu lalu terkonfirmasi, grafik, pengaturan, offline. |

- Backend menolak permintaan tidak terautentikasi, target di luar daftar, nilai di luar rentang, tipe salah, array salah panjang, topik lain, JSON rusak dan pembacaan retained. `online` dan `konfig` retained tidak cukup untuk mengaktifkan kendali. Data yang dimuat dari SQLite saat restart juga tidak mengaktifkannya.
- Pada Web, `— kWh` tetap kosong saat energi harian `null`; `0,0 W` hanya muncul setelah nilai nol diterbitkan. Event suhu dan alarm muncul langsung. Saklar 3 dapat terlapor ON saat relay 3 tetap OFF, lalu status relay berubah lewat telemetri baru.
- Penerima lokal memeriksa 11 target: empat saklar, empat prioritas, batas, trip dan mute. Contoh aktual: `terminalpintar/lab-13e8f21096481b/set/prio/3` dengan payload `7`. Berlangganan ulang ke jalur perintah tidak menghasilkan pesan retained. Setelah broker dihentikan dan dihidupkan lagi, langganan kembali aktif tanpa pengulangan perintah.
- Pengiriman saja, konfigurasi awal dan nilai yang tidak cocok tidak mengonfirmasi permintaan. Konflik target ditolak. Uji Web memeriksa data basi setelah 6 detik dan timeout 10 detik tanpa echo.
- Saat transaksi SQLite menahan kunci tulis, SSE tetap mengirim 111 lalu 222 W sebelum kunci dilepas. Kedua angka tersimpan sesudahnya. Uji pemisahan sumber memakai tabel lama dan beberapa identitas broker/perangkat dalam berkas sementara.
- Pemeriksaan sumber Flutter, metadata Web/Android, dan pohon aksesibilitas Web pada alur yang diuji tidak menemukan label mode lama.

### Tangkapan layar

- Web: [alarm dan event](docs/verifikasi/alarm.png) · [saklar ON, relay OFF](docs/verifikasi/pending.png) · [timeout dan kontrol nonaktif](docs/verifikasi/timeout.png).
- Android: [ringkasan](docs/verifikasi/final-alarm.png) · [menunggu](docs/verifikasi/final-pending.png) · [terkonfirmasi](docs/verifikasi/final-confirm.png) · [riwayat](docs/verifikasi/final-history.png) · [batas 905 W](docs/verifikasi/final-905.png) · [offline](docs/verifikasi/final-offline.png).

## Integritas arsip pada tahap pengujian lokal

SHA-256 sebelum dan sesudah identik. Tidak ada konfigurasi, perubahan atau unggahan firmware.

```text
e9ad524472e31f091ec077d87cfe11e8cbfb2710b55ae13b3e6f0062ab1d22ef  terminal_pintar.zip
33fd59577f76e67b9a0f10a4dc1f0f8386797011780b1b3aad2aa69ca7f2e111  terminal_pintar/terminal_pintar.ino
4e5a968975dc10f75ff33433ba97da7fdfe2001a8aeaed01e5fd40d51d1e40da  terminal_pintar/energi_bulanan.h
```

## Deploy terpisah setelah persetujuan upload

Salinan kerja `terminal_pintar/terminal_pintar.ino` menggunakan ID yang sesuai dengan backend, CA privat, akses MQTT TLS dan input Wi-Fi USB yang mendukung spasi. ZIP dan header energi asli tetap identik. Upload berhasil di COM7, ESP32-D0WDQ6, 115200 baud, dengan verifikasi hash oleh esptool untuk keempat bagian flash. Arduino ESP32 4.0.0 melaporkan 1.118.807 byte program dan 52.436 byte RAM global. SHA-256 hasil `terminal_pintar.ino.bin`: `f6f6d0d6395ade1e81f9049cbdb3e3b6b016770bbf2cf581e5ac2fbc8bfc597c`.

Mosquitto 2.1.4 Windows pada `192.168.1.82:18883` menerima Flask. Percobaan koneksi tanpa akun melalui TLS 1.3 ditolak. Dashboard lokal memberi HTTP 200. Setelah reset, status serial menyebut broker privat, empat suhu 29,0/29,0/29,8/29,2 °C dan keluaran `1111`. Tidak ada perintah saklar yang dikirim dari aplikasi.

Setelah pengisian Wi-Fi lewat USB, koneksi dari `192.168.1.108` dan Flask terlihat di listener TLS. Status API `online`, `fresh=true`, `ready=true`. Empat sampel SSE pada 12:12:21–12:12:27 WIB memberi selang penerimaan **2,004 / 2,007 / 1,995 detik**. SQLite sudah mencatat telemetri sumber privat. Konfigurasi terlapor 900 W, 50 °C, prioritas 4/3/2/1, saklar dan relay 1/1/1/1. Nilai suhu 29,0/29,0/29,8/29,3 °C. Tegangan `null`, frekuensi 0 Hz dan daya 0 W berasal dari perangkat. Alarm 0 tidak menjamin pembacaan listrik valid: sketch memeriksa kegagalan daya melalui `isnan(P)`.

## Perbaikan dan uji PZEM pada 17 Desember 2026

Pada build awal, konstruktor PZEM membuka UART sebelum konstruktor `Serial2` berjalan. Saat permintaan register gagal, `voltage()` mengembalikan `NaN` tetapi getter berikutnya dapat mengembalikan cache selama 200 ms. Akibatnya angka nol lama tidak dapat dianggap sebagai hasil ukur ketika tegangan kosong.

Build perbaikan menginisialisasi PZEM sekali saat siklus proteksi pertama. Sampel listrik yang gagal langsung dikirim sebagai `null`; sepuluh kegagalan berturut-turut memicu alarm PZEM. Upload ulang COM7 pada 115200 baud terverifikasi untuk keempat bagian flash. SHA-256 aplikasi ESP32: `4ab0d8092140ffc7badf62682e93e592ee0a7e962ab78b41393f7aac946b738e`.

| Waktu WIB | Pengamatan dari SQLite dan SSE |
| --- | --- |
| 12:23:17–12:23:25 | PZEM belum terbaca: alarm 1, tegangan, arus, daya dan energi `null`. |
| 12:24:07 | Tanpa beban: 236,7 V, 0,000 A, 0,0 W, 50,0 Hz, alarm 0. |
| 12:25:18–12:25:26 | Beban aktif: lima sampel SSE, 236,4–237,0 V, 0,036–0,038 A, 3,9–4,0 W, 50,0 Hz, alarm 0. Interval 2,001–2,002 detik. |

Uji ini membuktikan respons terhadap perubahan beban. Akurasi terhadap alat ukur acuan dan ketepatan patokan energi hari/bulan setelah pembacaan nol sebelumnya belum diverifikasi.

## Pindah Wi-Fi dengan broker privat

Build `4b59f31bc3ecea2c519b958a27acfe5764d89a567601947bedba60fedecf1460` berhasil diunggah ke COM7 dengan verifikasi empat bagian flash. Flask tersambung ke `127.0.0.1:18883`, identitas riwayat SQLite tetap sama. Sertifikat untuk nama laptop terverifikasi dan koneksi anonim ditolak. Delapan pengujian backend lulus.

Perintah **Pakai Wi-Fi laptop** melalui USB memindahkan ESP32 dari `192.168.1.108` ke `10.230.182.159`, dengan broker `10.230.182.1:18883`. Serial melaporkan MQTT tersambung. Empat sampel SSE 12:49:16–12:49:22 WIB menunjukkan `online`, `fresh=true`, `ready=true`, interval 2,009 / 1,998 / 2,001 detik, 235,8–236,0 V, 0,022–0,049 A, 1,6–3,1 W dan alarm 0. Perpindahan ini menguji pemilihan melalui USB, bukan pencarian otomatis mDNS.

## Pemeriksaan fisik tersisa

Cocokkan urutan alamat keempat probe dengan colokan, pembacaan PZEM dan pergantian energi WIB. Verifikasi Last Will, respons kontak relay dan jeda penyalaan, pemutusan serta pemulihan berdasarkan prioritas, proteksi panas dan kegagalan sensor, serta buzzer saat dibisukan. Ukur latensi tindakan aktual secara terpisah pada perangkat fisik.
