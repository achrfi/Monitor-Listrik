# Monitor Listrik

Flutter Web dan Android menampilkan satu terminal ESP32 melalui **ESP32 ↔ broker MQTT ↔ Flask ↔ Flutter**. Flask menyimpan riwayat di SQLite. Aplikasi hanya memerlukan alamat Flask dan token operator.

**[Konteks proyek dan pin ESP32](context.md)** · [Panduan teknologi, skrip, dan perintah Windows](PANDUAN.md) · [Reset token operator](PANDUAN.md#reset-token-operator) · [Menu demo](PANDUAN.md#menu-demo)

## Memantau dari HP

1. Buka **Ringkasan**. Cek koneksi, waktu pembaruan, alarm, lalu bandingkan daya total dengan batas ESP32. Jika pembacaan PZEM gagal, jangan mengandalkan proteksi daya.
2. Pilih **Kelola** untuk melihat izin saklar, keluaran relay dan riwayat suhu tiap colokan. Saat alarm suhu tinggi, Ringkasan menampilkan nomor dan suhu colokan yang terukur mencapai batas.
3. Pilih **Riwayat** untuk membandingkan nilai terakhir, minimum dan maksimum selama 1, 6 atau 24 jam. Tab **Daya**, **Energi** dan **Suhu** memakai skala dan kursor bersama. Pada tab Suhu, pilih satu colokan untuk grafik tunggal atau ketuk lagi untuk membandingkan keempat probe dengan warna dan bentuk penanda berbeda (lingkaran, kotak, segitiga, belah ketupat). Ketuk atau geser grafik untuk membaca nilai pada waktu tertentu, lalu tekan **Ke terbaru**. Garis terputus saat nilai kosong (`—`) atau jeda antarsampel mencapai 6 detik. Grafik energi memakai skala yang mengikuti rentang kWh kumulatif.
4. Buka **Biaya** (di layar lebar **Manajemen Listrik**) untuk mengatur tarif, mencatat pembelian token dan memantau anggaran terminal.
5. Buka **Pengaturan** untuk mengubah batas, prioritas, buzzer dan Wi-Fi. Saat pembacaan kedaluwarsa, ikon awan terputus tetap terlihat di bagian atas dan kontrol terkunci.

Desain antarmuka mengikuti tata letak dan palet [Smart Home App](https://getdesign.md/mobile-app-templates/smart-home-app), dengan pembacaan terhadap batas dari [Health Tracker App](https://getdesign.md/mobile-app-templates/health-tracker-app) di getdesign.md. Warna dan isi teks antarmuka dipertahankan dari iterasi sebelumnya: kuning amber untuk kontrol aktif dan daya, biru untuk suhu, hijau untuk status normal, dan merah koral untuk bahaya. Gaya grafik tetap memakai skala baru, kursor, legenda, tab Suhu, serta empat warna dan bentuk penanda probe (lingkaran, kotak, segitiga, belah ketupat) pada legenda, garis dan kursor; garis energi memakai ungu pada grafik. Angka suhu tiap colokan dan garis batas di kartu colokan memakai warna probe yang sama dengan grafik suhu (biru, pink, hijau, oranye). Navigasi ada di bawah pada HP dan di atas pada layar lebar. Ilustrasi lampu digambar di Flutter. Font Manrope dan JetBrains Mono tersedia lokal di `app/assets/fonts/`.

### Manajemen Listrik

Setelah memperbarui backend, hentikan proses dashboard lama dengan Ctrl+C dan jalankan `Mulai-Privat.cmd` lagi. Gunakan build Web atau APK terbaru. Data biaya, anggaran dan pembelian disimpan di SQLite per sumber perangkat dan dibagikan ke semua operator yang masuk ke server tersebut.

1. Buka **Biaya → Atur biaya**. Pilih **Pascabayar** untuk mengisi tarif Rp/kWh, misalnya `1444,70`, atau **Prabayar** untuk menggunakan harga efektif isi ulang terakhir. Masukkan angka tanpa pemisah ribuan.
2. Isi anggaran bulanan dalam rupiah atau kosongkan untuk menonaktifkan peringatan. Simpan. Anggaran hanya berlaku untuk pemakaian empat colokan terminal.
3. Untuk prabayar, segera setelah mengisi meter PLN, pilih **Catat isi ulang**. Masukkan nominal yang dibayar dan kWh yang diterima sesuai struk. Jangan masukkan kode token. ESP32 harus siap dan PZEM harus terbaca agar server dapat menyimpan angka kWh kumulatif sebagai patokan. Riwayat pembelian tetap ada saat berganti mode.

Manajemen Listrik menampilkan kWh hingga tiga angka desimal dan menyembunyikan nol di akhir pecahan. Contohnya, `1300,000` tampil sebagai `1300 kWh` dan `65,500` sebagai `65,5 kWh`. Nilai yang tersimpan tetap sama.

Biaya hari ini dan bulan ini adalah kWh terlapor ESP32 (WIB) dikali tarif aktif. Mengubah tarif atau mencatat token baru menghitung ulang estimasi periode tersebut. Tarif prabayar = nominal dibayar dibagi kWh yang diterima. Biaya sejak isi ulang dihitung dari selisih energi kumulatif terhadap patokan terakhir. Persentase membandingkan selisih ini dengan energi pembelian terakhir dan bisa melebihi 100%. **Aplikasi tidak membaca saldo meter PLN atau beban di luar terminal.** Jika angka PZEM turun, perbandingan sejak isi ulang dihentikan sampai pencatatan berikutnya.

Mulai tanggal 4, rata-rata harian dihitung dari `(kWh bulan ini − kWh hari ini) ÷ jumlah hari yang telah selesai`. Prediksi memakai rata-rata itu untuk setiap hari tersisa. Untuk hari ini digunakan nilai terbesar antara rata-rata dan konsumsi yang sudah terukur. Perkiraan mengasumsikan pencatatan sejak awal bulan dan pola pemakaian yang serupa; pemasangan di tengah bulan atau reset sensor dapat membuatnya kurang akurat. Hasilnya adalah estimasi biaya energi terminal, tanpa penambahan pajak, biaya tetap atau biaya layanan. Data yang hilang atau kedaluwarsa ditampilkan sebagai `—`.

Indikator anggaran berubah kuning pada 75%. Peringatan muncul saat prediksi melebihi anggaran, lalu saat biaya terukur mencapai 90% dan 100%. Web menampilkan peringatan di layar. APK memakai kanal **Anggaran listrik terminal** yang terpisah dari alarm bahaya, sekali per kondisi selama sesi untuk bulan dan anggaran yang sama. Peringatan biaya tidak mengubah relay, buzzer, atau batas proteksi.

### Notifikasi bahaya di Android

Setelah masuk lewat APK, izinkan notifikasi. Buka **Pengaturan → Alarm HP → Atur** untuk memeriksa kanal **Bahaya daya dan suhu**. Pilih nada alarm yang jelas dan periksa volume alarm HP. Suara bawaan memakai nada alarm sistem Android dan getaran, mengikuti pengaturan kanal, volume dan mode Jangan Ganggu. Opsi **Bisukan buzzer** hanya ditujukan ke buzzer ESP32.

| Kondisi | Pemicu notifikasi | Kapan suara bisa dipicu lagi |
| --- | --- | --- |
| Daya mendekati batas | Mulai 90% (810 W jika batas 900 W) | Setelah turun di bawah 85% |
| Batas daya tercapai | Mulai 100% atau ESP32 melaporkan alarm 3 | Setelah turun di bawah 95% dan alarm 3 selesai |
| Suhu tinggi | Suhu tiap colokan mencapai batas atau ESP32 melaporkan alarm 4 | Saat colokan lain mencapai batas, atau setelah suhu colokan turun lebih dari 2 °C di bawah batas lalu naik lagi |

Pemantauan menggunakan sesi SSE yang sama di depan maupun di latar belakang. Saat aplikasi diminimalkan, periksa notifikasi pemantauan ESP32. Jika koneksi terputus, peringatan berdasarkan data lama dibersihkan. Alarm dapat berbunyi kembali saat data baru menunjukkan bahaya. Keluar dari akun, menghapus aplikasi dari daftar aplikasi terakhir, penghentian proses oleh Android, atau kehilangan koneksi menghentikan pemantauan. Aplikasi harus tersambung kembali untuk menerima data. Pembatasan baterai dan jaringan saat layar terkunci bisa menunda peringatan.

Versi Web menampilkan peringatan di layar. Notifikasi sistem dan bunyi alarm HP memerlukan APK Android. Jangan mengandalkan HP sebagai pengaman listrik; ESP32 tetap menentukan proteksi. Daya yang tidak terbaca tidak bisa memicu peringatan ambang watt.

## Setelah clone

1. Siapkan broker MQTT dengan TLS, akun terpisah untuk ESP32 dan Flask, serta izin topik sesuai bagian [Data dan kendali](#data-dan-kendali). Sertifikat server harus mencakup nama mDNS laptop dan, jika Flask terhubung melalui loopback, IP `127.0.0.1`.
2. Salin `terminal_pintar/mqtt_local.example.h` menjadi `terminal_pintar/mqtt_local.h`. Isi ID perangkat, MAC unik, nama broker, port, akun perangkat dan sertifikat CA publik. Untuk sketch `terminal_pintar/terminal_pintar.ino`, gunakan Arduino ESP32 dengan PubSubClient, OneWire, DallasTemperature dan PZEM004Tv30.
3. Ikuti [konfigurasi dan build Windows](#menjalankan-di-windows-dengan-broker-lain). Gunakan ID perangkat yang sama, akun Flask, `tls: true`, port TLS broker dan `ca_file` untuk CA privat. Konfigurasi lokal dan hasil build tidak disertakan dalam repo.

## Windows dengan Mosquitto portabel yang sudah dikonfigurasi

Setelah laptop tersambung ke Wi-Fi, jalankan dari folder proyek di Command Prompt (CMD) atau PowerShell:

```bat
.\Mulai-Privat.cmd
```

Di laptop, buka **http://127.0.0.1:8080/**. Di HP, sambungkan ke Wi-Fi yang sama dan gunakan [HTTPS untuk HP](#https-untuk-hp) agar tersedia fitur tambah jaringan. Masuk dengan token dari `server\data\operator.txt` (atau `IOT_OPERATOR_TOKEN` jika diatur sendiri). Jangan bagikan token atau menempelkannya di log.

Kedua peluncur mengaktifkan akses LAN secara default di semua antarmuka IPv4. Gunakan hanya pada jaringan tepercaya: HTTP dashboard mengirim token tanpa enkripsi. TLS melindungi jalur MQTT. Untuk membatasi akses ke laptop, jalankan `.\Mulai-Privat.cmd -LocalOnly` atau `.\Mulai-Monitor.cmd -LocalOnly`. Opsi lama `-AllowLanDashboard` tetap diterima. Untuk mengganti mode, hentikan dashboard dengan Ctrl+C di terminal server sebelum menjalankannya kembali. Broker yang sudah aktif tetap berjalan.

Cukup jalankan server sekali. Jika dashboard proyek ini sudah aktif, kedua skrip menampilkan alamatnya dan tidak membuat server kedua. Jika aplikasi lain memakai port itu, periksa pemilik port sebelum melanjutkan. Sebelum berlangganan MQTT, backend juga mengunci berkas pendamping `<database>.writer` agar satu database hanya menerima data dari satu proses. Kunci dilepas saat proses berakhir; berkasnya boleh tetap ada.

### Mengganti token operator

Dari CMD atau PowerShell di folder proyek, jalankan **sekali** untuk membuat token acak baru:

```bat
.\Mulai-Privat.cmd -GantiToken
```

Jika broker sudah aktif, cukup gunakan `.\Mulai-Monitor.cmd -GantiToken`. Di CMD, membuka `.ps1` langsung bisa menampilkan isi skrip di Notepad. Peluncur `.cmd` memanggil PowerShell dan meneruskan semua opsi. Gunakan `-Port` yang sama jika dashboard tidak memakai 8080. Setiap pemanggilan dengan `-GantiToken` mengganti token lagi. Tanpa opsi ini, skrip mempertahankan token yang ada.

Saat server aktif, token baru langsung berlaku untuk permintaan API. Aliran data lama berhenti saat pesan berikutnya atau saat pemeriksaan koneksi berikutnya (sekitar tiga detik). Buka `server\data\operator.txt` secara lokal, pilih **Keluar** di dashboard, lalu masuk ulang dengan token baru. Jika server belum berjalan, skrip juga menjalankan server. Penggantian ini tidak mengubah akun MQTT, Wi-Fi ESP32, atau riwayat.

Jika memakai `IOT_OPERATOR_TOKEN`, ubah variabel tersebut di sumbernya dan jalankan ulang server. Opsi `-GantiToken` hanya untuk token dari berkas.

Mosquitto portabel dan berkas TLS berada di `%LOCALAPPDATA%\MonitorListrik\`. Broker menerima MQTT di port `18883` pada antarmuka IPv4 laptop dengan TLS minimum 1.2, akun terpisah, dan izin per topik. Flask memakai `127.0.0.1:18883` sehingga pergantian Wi-Fi tidak memindahkan koneksi lokalnya. `history_host` di `server/data/mqtt.json` hanya mempertahankan identitas riwayat SQLite untuk broker yang sama, bukan alamat koneksi. Hapus opsi tersebut jika beralih ke broker lain.

Salinan kerja di `terminal_pintar/` memakai akun ESP32 dan CA dari `mqtt_local.h` yang diabaikan Git. Simpan header, binary, kunci privat, serta berkas akun secara privat. Jangan salin akun Flask ke perangkat atau Flutter. Sketch memakai waktu NTP sebelum memeriksa sertifikat. ZIP unduhan tetap berisi kode asli.

### Tambah Wi-Fi dari dashboard

1. Pastikan ESP32 online di jaringan lama dan dashboard menerima data baru. Buka `http://127.0.0.1:8080/` di laptop server atau gunakan HTTPS dari HP seperti di bawah.
2. Masuk dengan token operator. Pilih **Pengaturan → Wi-Fi ESP32 → Tambah jaringan**. Ketik nama Wi-Fi 2,4 GHz persis seperti di router (1–32 byte UTF-8) dan sandi (8–63 karakter ASCII yang dapat dicetak, termasuk spasi). Nama dan sandi harus berbeda.
3. Tekan **Simpan**. Nama baru muncul di daftar setelah ESP32 mengonfirmasi penyimpanan. Wi-Fi aktif tetap tersambung. Sandi baru akan diuji saat memilih **Pakai**. Jika penyimpanan belum terverifikasi, periksa daftar terlebih dahulu.

ESP32 menyimpan maksimal delapan jaringan. Aplikasi menolak SSID duplikat agar sandi jaringan yang sudah berfungsi tidak tertimpa. Untuk memperbaiki sandi, menghapus jaringan saat penuh, atau memulihkan perangkat yang offline, gunakan USB. Fitur ini memerlukan firmware yang melaporkan `konfig.wifi.add` dan koneksi ke broker privat. Formulir menggunakan input manual, tanpa pemindaian atau Bluetooth.

#### HTTPS untuk HP

Pada laptop yang sudah disiapkan, salin **hanya** sertifikat publik `server\data\Monitor-Listrik-CA.crt` langsung dari laptop ke HP melalui jalur tepercaya. Jangan pindahkan berkas `.key`, kredensial broker atau folder `private`. Pemasangan CA memberi kepercayaan pada sertifikat yang ditandatangani CA tersebut; lakukan hanya pada perangkat milik sendiri jika Anda mempercayai pengelolanya. Alternatifnya, gunakan form di laptop tanpa memasang CA di HP.

Di Android, gunakan menu keamanan **Instal sertifikat → Sertifikat CA** (nama menu bergantung pada perangkat). Buka alamat HTTPS yang tercetak di terminal, termasuk nomor port, misalnya `https://<nama-laptop>.local:18443/`. IP laptop juga dapat digunakan jika tercantum dalam sertifikat. Gunakan Wi-Fi yang sama. Jangan lanjut jika muncul peringatan sertifikat. HTTP lewat LAN tetap tersedia untuk pemantauan di jaringan tepercaya, tetapi token operator tidak terenkripsi melalui HTTP. Form sandi hanya tersedia melalui HTTPS atau loopback laptop.

Saat memakai port HTTP 8080, peluncur juga membuka HTTPS jika `%LOCALAPPDATA%\MonitorListrik\private\dashboard.pem` dan `dashboard.key` tersedia. Jika Windows mencadangkan port 8443 (`WinError 10013`) atau port sedang dipakai, peluncur mencoba 18443, 28443, lalu 38443. Jalankan `.\Mulai-Privat.cmd` kembali untuk melihat alamat aktif. `-LocalOnly` membatasi kedua listener ke loopback.

Untuk instalasi lain, gunakan sertifikat server dengan nama DNS/IP laptop di SAN dan kunci privat terpisah dari broker. Salin sertifikat CA publik yang sesuai ke HP. Perbarui sertifikat jika kedaluwarsa atau nama laptop berubah. Untuk peluncuran manual, sertakan `--https-port <port-tersedia> --cert <sertifikat> --key <kunci>` bersama argumen `python -m server`. Kedua listener berbagi satu proses, satu penulis SQLite, dan satu koneksi MQTT.

### Pindah Wi-Fi tanpa USB

Di **Pengaturan → Wi-Fi ESP32**, periksa nama Wi-Fi aktif. Saat perangkat online dan semua perintah selesai, pilih **Pakai** pada jaringan 2,4 GHz yang tersimpan, lalu **Pindahkan ESP32**. Daftar ini berisi jaringan yang pernah disimpan dan tidak menjamin sinyalnya sedang tersedia. Aplikasi hanya memindahkan ESP32.

Selama perpindahan, data langsung terputus sementara. Segera hubungkan laptop yang menjalankan broker dan HP ke jaringan tujuan. Jika IPv4 laptop berubah, buka `http://<IP-baru>:8080/` di HP. Jalankan `.\Mulai-Monitor.cmd` ulang untuk melihat alamat saat ini. ESP32 mengingat jaringan tujuan setelah MQTT privat berhasil terhubung. Jika gagal masuk Wi-Fi atau broker tidak dapat dijangkau selama sekitar 45 detik setelah Wi-Fi tersambung, ESP32 mencoba jaringan sebelumnya atau cadangan. Jika perangkat sudah offline dan tidak bisa kembali, gunakan USB.

### Tambah jaringan, ganti sandi, dan pemulihan lewat USB

Untuk mengatur Wi-Fi 2,4 GHz, hubungkan ESP32 lewat USB, tutup Serial Monitor dan klik dua kali **`Atur-WiFi.cmd`** (COM7). Untuk port lain, sesuaikan perintah ini (memerlukan `pyserial` dan Tkinter):

```powershell
.\.venv\Scripts\pythonw.exe tools\wifi_esp32.py --port COM7
```

Ketik SSID baru lalu pilih **Tambah jaringan**, atau pilih SSID tersimpan dari daftar lalu **Ganti sandi**. Nama dan sandi boleh mengandung spasi. ESP32 menyimpan hingga 8 jaringan secara permanen. Saat masih tersambung, menyimpan tidak memutus koneksi atau menguji sandi baru. Untuk memulai pemindaian ulang secara manual, tutup dialog lalu kirim `wifi connect` di Serial Monitor (115200 baud, Newline). Ini memutus Wi-Fi sementara dan tidak mengubah prioritas.

Saat menyala kembali, ESP32 mendahulukan jaringan terakhir yang berhasil terhubung ke MQTT atau yang baru dipilih lewat **Pakai Wi-Fi laptop**. Prioritas disimpan di memori nonvolatil (`wifiPref`). ESP32 mencoba SSID ini meski belum terlihat saat pemindaian, kemudian mencoba jaringan tersimpan lain menurut kekuatan sinyal. Jika jaringan cadangan berhasil masuk MQTT, jaringan itu menjadi prioritas berikutnya. `wifi status` menampilkan `prioritas=1` jika Wi-Fi aktif cocok dengan pilihan tersimpan. USB tidak diperlukan selama ESP32 mendapat catu daya yang memadai.

Untuk pindah jaringan, hubungkan laptop ke SSID tujuan. Buka `Atur-WiFi.cmd` dan pilih **Pakai Wi-Fi laptop**. Ini mengirim SSID serta IPv4 adaptor `Wi-Fi` lewat USB, lalu meminta ESP32 memprioritaskan SSID tersebut pada pemindaian berikutnya. Jika SSID belum tersimpan, tambahkan dulu dan tekan tombol itu lagi. ESP32 menyimpan IP per jaringan, mencoba pencarian nama laptop melalui mDNS saat perlu, dan memverifikasi nama `<nama-laptop>.local` terhadap sertifikat TLS meskipun IP diberikan lewat USB. Bila mDNS diblokir dan IP berubah, ulangi **Pakai Wi-Fi laptop**. Tidak perlu upload ulang hanya untuk mengganti IP.

Jika Wi-Fi tersambung tetapi broker belum tersambung selama 45 detik dan ada beberapa jaringan tersimpan, ESP32 memindai ulang untuk mencoba jaringan berikutnya. Laptop harus aktif, jaringan harus mengizinkan komunikasi antarklien, dan saat boot ESP32 memerlukan waktu NTP untuk validasi sertifikat. Periksa **Broker terhubung**, **ESP32 online** dan waktu pembaruan di Ringkasan. Skrip tidak mengubah firewall.

**Cek Wi-Fi ESP32** membaca nama jaringan dan IP langsung lewat USB tanpa mengubah koneksi. Jika konfirmasi pindah terlambat, aplikasi memeriksa status tanpa mengirim ulang perintah pindah. Bila akses COM7 ditolak, tutup jendela lama Atur-WiFi dan aplikasi lain yang memakai port itu. Jika Windows gagal membaca Wi-Fi laptop, periksa adaptor `Wi-Fi` dan izin lokasi Windows.

Jika aplikasi melaporkan bahwa firmware tidak mengenali `wifi use`, ESP32 bisa saja menyimpan jaringan lewat `wifi add` tetapi belum mendukung pemilihan Wi-Fi laptop. Gunakan sketch `terminal_pintar/terminal_pintar.ino` dengan konfigurasi MQTT privat. Sebelum upload, cabut semua beban dan suplai PLN, sisakan USB saja. Upload me-reset board dan relay dapat aktif otomatis setelah sekitar 5 detik.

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

   ```bat
   .\Mulai-Monitor.cmd
   ```

   Skrip menyiapkan `.venv`, memasang dependensi yang kurang, membuat `server/data/operator.txt` bila perlu, lalu menjalankan Waitress di `0.0.0.0:8080`. Untuk akses khusus laptop, tambahkan `-LocalOnly`. Biarkan terminal terbuka. Untuk port lain, tambahkan `-Port 8081`.
5. **Dashboard** — Buka `http://localhost:8080` dan masukkan token operator dari `server\data\operator.txt` atau `IOT_OPERATOR_TOKEN`. Di HP satu jaringan, buka `http://IP-LAPTOP:8080` atau instal `app/build/app/outputs/flutter-apk/app-release.apk` dan isi alamat tersebut di aplikasi. APK lokal menggunakan kunci debug. Bila HP tidak tersambung, periksa IPv4 laptop, isolasi Wi-Fi dan izin TCP 8080 pada profil privat.

Untuk menjalankan manual, pasang `python -m pip install -r requirements.txt` dalam virtual environment, tetapkan `IOT_OPERATOR_TOKEN` ke token acak privat, lalu `python -m server --host 127.0.0.1 --port 8080`. `IOT_MQTT_CONFIG` dan `IOT_DB` dapat menunjuk ke berkas konfigurasi dan database terpisah. Jalankan satu proses backend per database. Kode lama di `firmware/` dan jembatan USB tidak digunakan oleh layanan ini.

## Data dan kendali

- **Ringkasan:** Satu PZEM mengukur total instalasi. Energi kumulatif berasal dari PZEM; energi harian/bulanan mengikuti waktu WIB perangkat. `—` menandai pembacaan tidak tersedia. Waktu penerimaan disimpan dalam UTC dan ditampilkan menurut jam lokal penampil. Umur ditampilkan sebagai rentang atau batas bawah pada pembaruan terakhir, tanpa timer penyegaran.
- **Colokan:** `konfig.saklar` adalah izin pengguna, sedangkan `telemetri.relay` adalah keluaran yang dilaporkan ESP32. Saklar ON bisa berpasangan dengan relay OFF. Tidak ada pengukuran kontak fisik atau daya per colokan. Grafik suhu, minimum, maksimum, durasi relay ON dan jumlah perubahan dihitung dari sampel satu jam terakhir. Durasi hanya menjumlahkan selang kurang dari 6 detik dengan status sama di kedua ujungnya. Transisi dihitung jika status berbeda dalam selang kurang dari 6 detik. Data kosong dan jeda panjang tidak dijembatani. Pencatatan dapat melewatkan perubahan di antara dua sampel.
- **Riwayat:** Grafik daya total dan energi kumulatif untuk 1, 6 atau 24 jam, dengan maksimal 100 kejadian terbaru pada rentang itu. Sampel dan kejadian disimpan di tabel baru `mqtt_log` sesuai host, port, dan ID. Database bawaan `server/data/monitor.sqlite3`; tabel HTTP/USB lama tidak dibaca atau dihapus. Penulisan berlangsung berurutan di thread terpisah. Jika penyimpanan gagal atau antrean 2.048 entri penuh, server mencatat kesalahan dan pemantauan langsung tetap berjalan. Firmware tidak memulihkan kejadian yang hilang saat MQTT terputus.
- **Pengaturan:** Saat beban berlebih, ESP32 memutus colokan aktif dengan angka prioritas terbesar lebih dulu (1 paling dipertahankan, 9 paling awal diputus). Saat penyalaan atau pemulihan, angka terkecil didahulukan di antara colokan yang memenuhi syarat. Jika angkanya sama, nomor colokan terbesar diputus dulu dan nomor terkecil dinyalakan dulu. Proteksi suhu tetap berlaku dan alarm panas tetap berbunyi saat buzzer dibisukan.

Firmware `terminal_pintar` dan dashboard perlu diperbarui bersamaan karena urutan prioritas berubah. Dengan nilai awal `[1,2,3,4]`, jika semua aktif, colokan 4 diputus dulu, lalu 3, 2 dan 1 selama daya masih melebihi batas. Pengaturan yang sudah tersimpan di ESP32 mengesampingkan nilai awal. Periksa angka di **Pengaturan** sebelum memasang beban.

### Antarmuka

Semua `/api/` memerlukan `Authorization: Bearer <token operator>`.

| Endpoint | Perilaku |
| --- | --- |
| `GET /api/state` | Snapshot saat masuk. |
| `GET /api/state/stream` | SSE: snapshot awal lalu pembaruan langsung. Maksimum 8 penampil. Heartbeat saat idle; nonaktifkan buffering jika memakai proxy. |
| `POST /api/billing` | `revision` dari `state.billing`, `mode` (`postpaid`/`prepaid`), `rate_cents` (seperseratus rupiah/kWh, boleh `null` pada prabayar), `budget` (rupiah atau `null`). |
| `GET /api/billing/purchases` | Riwayat pembelian terbaru dahulu, waktu WIB, nominal rupiah dan energi Wh. |
| `POST /api/billing/purchases` | `revision`, `amount` (rupiah), `wh` (Wh). Server menentukan patokan dari PZEM. Versi lama ditolak dengan 409 agar tidak tercatat dua kali. |
| `GET /api/history?hours=1` | Sampel dan kejadian untuk 1/6/24 jam. Grafik kemudian diperbarui lewat SSE. |
| `POST /api/commands` | JSON seperti `{"target":"prio/3","value":7}`. HTTP 202 berarti menunggu konfirmasi. |
| `POST /api/wifi` | JSON `{"session":123,"slot":2}` dengan sesi dari `konfig.wifi` dan nomor slot 1–8. HTTP 202 berarti ESP32 belum terverifikasi di jaringan tujuan. |
| `POST /api/wifi/networks` | JSON dengan `session`, `ssid`, `password`. HTTP 202 menandakan pengiriman; periksa `commands.wifi_add` dan daftar SSID lewat SSE. |

Paho memakai client ID `flask-…` tersendiri dan berlangganan ulang setelah reconnect. Topik masuk di bawah `terminalpintar/<device_id>/` adalah `status` dan `konfig` (retained), `telemetri` dan `event` (non-retained). Konfigurasi dan `online` saja belum cukup: kontrol juga memerlukan broker tersambung dan telemetri baru berumur kurang dari 6 detik.

Perintah diterbitkan ke `set/<target>` sebagai angka polos, QoS 0, `retain=false`. Target yang diizinkan: `batas` 50–2000 W, `trip` 40–80 °C, `saklar/1`…`saklar/4` 0/1, `prio/1`…`prio/4` 1–9, `mute` 0/1. Satu permintaan aktif per target, batas waktu 10 detik. Hanya publikasi `konfig` baru yang cocok setelah pengiriman dapat mengonfirmasi nilai. Tanpa ID ACK, kecocokan tidak membuktikan siapa pengirimnya. Lihat telemetri berikutnya untuk keluaran relay. Tidak ada pengiriman ulang setelah koneksi putus.

Pilihan Wi-Fi memakai izin terpisah di `terminalpintar/<device_id>/set/wifi`: akun Flask hanya menulis, akun ESP32 hanya membaca. Payload desimal `session × 10 + slot`, QoS 0, `retain=false`. Sesi berganti saat ESP32 masuk MQTT dan saat daftar berubah. `konfig.wifi` memuat sesi, slot aktif, dan SSID dalam heksadesimal yang diterjemahkan Flask menjadi nama jaringan. Sistem menunggu konfigurasi langsung sesi baru dan telemetri segar hingga 100 detik, dengan kontrol lain dinonaktifkan selama menunggu.

Penambahan jaringan memakai topik khusus `terminalpintar/<device_id>/provision/wifi` (Flask tulis, ESP32 baca, QoS 0, `retain=false`). Format biner: sesi 4 byte big-endian, panjang SSID dan sandi masing-masing 1 byte, lalu isi kedua kolom. Flask dan broker memproses sandi dalam memori melalui koneksi terenkripsi; jangan aktifkan pencatatan isi permintaan atau pesan. ESP32 menyimpannya di NVS. Sandi tidak masuk ke konfigurasi terlapor, SQLite, SSE, atau respons API. Konfirmasi penyimpanan memerlukan sesi baru dan SSID yang sesuai dari publikasi langsung dalam 10 detik. Server tidak mengirim ulang saat koneksi terputus.

### Acuan perangkat

Relay aktif HIGH untuk colokan 1–4: GPIO 25/26/27/33. Empat DS18B20 berbagi GPIO 4; indeks 0–3 mengikuti pengurutan alamat 1-Wire. UART2 PZEM: RX 16, TX 17. Buzzer aktif HIGH GPIO 23, LED Wi-Fi GPIO 2. Firmware melakukan proteksi sekitar setiap 1 detik dan menerbitkan telemetri sekitar setiap 2 detik. Event dan konfigurasi dikirim terpisah. Interval ini berbeda dari latensi tampilan maupun waktu tindakan relay.

`terminal_pintar/validasi_pzem.h` memeriksa jangkauan PZEM-004T v3 dan konsistensi daya aktif terhadap tegangan × arus. Bacaan daya yang tidak masuk akal tidak boleh memicu alarm beban atau masuk ke estimasi pemulihan colokan. Data listrik yang tidak valid ditampilkan sebagai `—`. Jika angkanya tidak masuk akal, firmware memberi alarm PZEM; jika sensor tidak merespons, ambangnya 10 kali gagal berturut-turut. Batas beban pengguna tetap terpisah dari jangkauan sensor. Jangan mengandalkan proteksi daya saat sensor bermasalah. Riwayat kejadian lama tetap tersimpan setelah alarm aktif hilang.

## Emulator Android tanpa simulasi

Klik dua kali `Mulai-Emulator.cmd` di Windows. Peluncur membuka AVD `Monitor_Listrik` di `emulator-5564`, lalu membandingkan SHA-256 APK terpasang dengan `app\build\app\outputs\flutter-apk\app-release.apk`. Jika aplikasi belum ada atau isi APK berbeda, peluncur memasang build lokal tanpa menghapus data aplikasi. Setelah pembaruan, masuk kembali jika diminta. Jika APK sama, peluncur langsung membuka aplikasi dan mempertahankan sesi yang masih aktif.

Peluncur tidak membuat build, membaca token, atau menjalankan server. Setelah mengubah kode Flutter, jalankan `flutter build apk --release` dari folder `app` sebelum membuka emulator. Jika APK lokal tidak tersedia, peluncur memberi peringatan dan membuka aplikasi yang sudah terpasang.

- `.\Mulai-Emulator.cmd -EmulatorOnly` membuka Android saja.
- `.\Mulai-Emulator.cmd -UpdateApk` memaksa pemasangan ulang APK lokal meskipun isinya sama.

Sebaiknya tutup emulator demo lebih dulu. Jika ada emulator lain saat jendela baru dibuka, peluncur menggunakan mode `-read-only` sehingga perubahan di Android selama sesi itu hilang saat jendela ditutup.

Untuk memantau perangkat asli, jalankan `Mulai-Privat.cmd` jika server belum aktif. Di layar login emulator, ganti **Alamat server** menjadi `http://10.0.2.2:8080` dan masukkan token operator dari `server\data\operator.txt`. `10.0.2.2` mengarah ke laptop dari emulator Android dan tetap sama saat Wi-Fi laptop berubah. ESP32 tetap perlu terhubung ke broker. Perintah yang diberikan setelah login dapat mengendalikan perangkat fisik.

## Demo daya, suhu dan biaya listrik di emulator

Dari Windows, jalankan `.\Demo-Skenario.cmd` atau klik dua kali berkas tersebut. Prasyaratnya: `.venv` sudah disiapkan oleh `Mulai-Privat.cmd`, APK release ada di `app\build\app\outputs\flutter-apk\app-release.apk`, AVD `Monitor_Listrik` berukuran 1080×2280 tersedia, dan Mosquitto portabel sudah terpasang. Skrip memakai AVD yang sesuai di `emulator-5562` atau membuka jendela demo baru dengan audio aktif. Port `5564` khusus untuk emulator biasa.

Jika emulator biasa sudah aktif, demo baru memakai profil terpisah `Monitor_Listrik_Demo` di `%LOCALAPPDATA%\MonitorListrik\demo-avd`. Skrip hanya menyalin konfigurasi perangkat virtual. Menjalankan dua emulator sekaligus membutuhkan RAM dan ruang penyimpanan tambahan.

Skrip memasang ulang APK, menghapus data aplikasi uji, login ke backend laboratorium lewat ADB reverse, lalu menjalankan broker MQTT dan SQLite sementara di loopback. Data asli, token operator, dan ESP32 fisik tidak disentuh. Setelah masuk menu, pilih skenario:

| Pilihan | Skenario |
| --- | --- |
| `1` | Daya 810 W dari batas 900 W (90%). |
| `2` | Daya berlebih 990 W dari batas 900 W. |
| `3` | Suhu 49,5 °C pada Colokan 3 dan 4; hanya garis batas visual yang hampir penuh. |
| `4` | Suhu 58 °C dan 62 °C; alarm suhu, bunyi, getaran, dan relay Colokan 3–4 tampil OFF dari telemetri sintetis. |
| `5` | Kembali ke 330 W, suhu normal dan awal bulan tanpa peringatan biaya. |
| `6` | Demo lengkap berurutan: daya, suhu, lalu biaya prabayar. |
| `7` / `8` | Buka atau tutup panel notifikasi emulator. |
| `9` | Simpan tangkapan layar, log notifikasi, dan log getaran skenario aktif. |
| `10` | Anggaran 75%: Rp112.500. Indikator kuning, tanpa notifikasi. |
| `11` | Terpakai Rp130.500. Prediksi Rp157.500 memicu **Prediksi melebihi anggaran**. |
| `12` | Anggaran 90%: Rp135.000. Notifikasi **Anggaran hampir habis**. |
| `13` | Anggaran 100%: Rp150.000. Notifikasi **Batas anggaran tercapai**. |
| `14` | Demo biaya prabayar otomatis: keempat tahap, panel notifikasi dan tangkapan layar. |
| `0` | Keluar. |

Untuk langsung melihat **Manajemen Listrik**, pilih `14`. Skrip membuka tab **Biaya** dan mencatat pembelian simulasi Rp150.000 untuk 100 kWh. Pilihan `10`–`13` menjalankan masing-masing tahap dalam mode pascabayar. Kedua mode memakai tarif Rp1.500/kWh dan anggaran Rp150.000. Selama demo biaya, daya tetap 330 W dan suhu normal. Notifikasi **Anggaran listrik terminal** terpisah dari alarm bahaya. Gunakan `7` untuk memeriksa panel secara manual dan `8` untuk menutupnya.

Setiap pilihan biaya memulai ulang simulasi bulan dan anggaran agar notifikasi dapat diputar ulang. Satu putaran otomatis menambahkan satu pembelian ke riwayat sementara. Nominal, pembelian, dan pengaturan demo hanya berlaku di laboratorium. Biarkan aplikasi di layar utama tanpa dialog selama perpindahan tab otomatis.

Telemetri terakhir dikirim ulang tiap dua detik selama skrip terbuka agar tampilan tidak kedaluwarsa. Bukti tersimpan di `logs\demo-skenario\<waktu>\`. Setelah skrip ditutup, aplikasi tetap terhubung ke backend laboratorium yang sudah berhenti; untuk kembali ke server asli, keluar akun lalu login ulang di APK. Suara alarm mengikuti volume emulator dan Windows, sedangkan getaran fisik tidak dapat dirasakan pada emulator.

## Verifikasi lokal tanpa perangkat

Dari folder `app`, jalankan `dart analyze lib test`, `dart test/costs_check.dart`, `dart test/hazards_check.dart` dan `dart test/series_check.dart`. Uji biaya memeriksa format rupiah, masukan desimal dan pencegahan notifikasi berulang. Uji Python di bawah mencakup perhitungan, pergantian bulan, penyimpanan pembelian, reset PZEM dan penolakan formulir ganda.

Kompilasi `tests/test_pzem.cpp`, `tests/test_prioritas.cpp` dan `tests/test_pilihan_wifi.cpp` secara terpisah dengan kompiler C++11 dan jalankan ketiga hasilnya. Uji mencakup validasi pengukuran PZEM, urutan pemutusan dan penyalaan, angka prioritas yang sama, colokan yang tidak memenuhi syarat, serta validasi sesi dan nomor jaringan Wi-Fi.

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
