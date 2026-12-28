# Monitor Listrik — terminal pintar empat colokan berbasis ESP32

**Monitor Listrik** adalah proyek Internet of Things (IoT) untuk memantau satu terminal listrik berisi empat colokan. Pengguna dapat melihat daya total, mengetahui colokan yang panas, menentukan urutan pemutusan beban, serta memperkirakan biaya listrik melalui Web dan Android. ESP32 menjalankan proteksi lokal agar keputusan relay tetap dapat diambil saat koneksi jaringan terputus.

**Navigasi:** [Latar belakang](#latar-belakang) · [Tujuan](#tujuan-dan-manfaat) · [Arsitektur](#arsitektur-sistem) · [Pin ESP32](#pemetaan-pin-esp32) · [Proteksi](#cara-kerja-proteksi) · [Alarm](#kode-alarm-esp32) · [Biaya](#energi-dan-biaya-listrik) · [Pengujian](#pengujian-dan-batasan)

## Latar belakang

Beberapa perangkat sering menggunakan satu terminal listrik secara bersamaan. Masing-masing perangkat mungkin hanya membutuhkan sedikit daya, tetapi jumlahnya dapat melampaui batas yang ditetapkan pengguna. Ketika itu terjadi, perangkat yang perlu tetap menyala bisa ikut kehilangan daya jika seluruh terminal dimatikan sekaligus.

Daya total juga tidak cukup untuk menunjukkan kondisi setiap colokan. Satu titik bisa mengalami kenaikan suhu saat daya gabungan masih di bawah batas. Di sisi lain, angka daya sesaat dalam watt belum menjawab pertanyaan pengguna tentang energi yang sudah dipakai dan perkiraan biaya hingga akhir bulan.

Proyek ini menggabungkan tiga fungsi dalam satu terminal: **pengukuran listrik bersama, pemantauan suhu per colokan, dan pengaturan beban berdasarkan prioritas**. Riwayat pengukuran serta estimasi biaya membantu pengguna mengevaluasi pola pemakaian setelah kejadian berlalu.

## Tujuan dan manfaat

| Pertanyaan pengguna | Tujuan sistem | Manfaat |
| --- | --- | --- |
| Berapa daya yang sedang dipakai? | Mengukur tegangan, arus, daya aktif, energi, frekuensi dan faktor daya. | Pengguna dapat membandingkan daya total dengan batas yang dipilih. |
| Colokan mana yang panas? | Membaca empat sensor suhu dan mengaitkannya dengan colokan yang diawasi. | Pengguna dapat mengenali lokasi yang perlu diperiksa. |
| Perangkat mana yang dipertahankan saat beban berlebih? | Menentukan urutan pemutusan dan pemulihan relay berdasarkan prioritas. | Beban yang kurang penting dapat dilepas terlebih dahulu. |
| Apakah pemakaian masih sesuai anggaran? | Menghitung biaya harian, bulanan dan prediksi akhir bulan. | Pengguna dapat menyesuaikan pemakaian sebelum anggaran terlampaui. |
| Apa yang terjadi jika jaringan putus? | Memisahkan tugas proteksi ESP32 dari komunikasi Wi-Fi dan MQTT. | Proteksi lokal tetap berjalan selama perangkat mendapat daya dan sensor yang diperlukan berfungsi. |

## Arsitektur sistem

```mermaid
flowchart LR
    P["1 PZEM-004T v3"] -->|UART2| E["ESP32"]
    T["4 DS18B20"] <-->|1-Wire| E
    E --> R["4 kanal relay"]
    E --> B["Buzzer dan LED"]
    E <-->|MQTT melalui TLS| M["Mosquitto privat"]
    M <-->|MQTT melalui TLS| F["Backend Python / Flask"]
    F <--> D[("SQLite")]
    F -->|Data langsung melalui SSE| A["Flutter Web dan Android"]
    A -->|Permintaan API| F
```

1. **Perangkat:** ESP32 membaca sensor, memeriksa batas daya dan suhu, lalu menentukan keluaran relay. Tugas proteksi berjalan sekitar sekali per detik, terpisah dari proses jaringan.
2. **Komunikasi:** ESP32 mengirim telemetri sekitar setiap dua detik melalui Wi-Fi 2,4 GHz ke broker Mosquitto privat. Status koneksi, konfigurasi dan kejadian dikirim melalui topik terpisah di `terminalpintar/<device_id>/`.
3. **Server di laptop:** Python menggunakan Paho MQTT untuk menerima pesan. Flask menyediakan API, SQLite menyimpan riwayat dan pengaturan biaya, sedangkan Server-Sent Events (SSE) meneruskan pembaruan ke aplikasi.
4. **Aplikasi:** pengguna masuk dengan token operator. Flutter menampilkan **Ringkasan**, **Kelola**, **Riwayat**, **Biaya** dan **Pengaturan**. Layanan Android menangani notifikasi pemantauan, bahaya dan anggaran.

Contohnya, saat pengguna mengizinkan colokan 2 menyala, aplikasi meneruskan permintaan melalui server dan broker. ESP32 tetap memeriksa kondisi proteksi. Karena itu, **saklar ON** menunjukkan izin pengguna, sedangkan **relay OFF** dapat menunjukkan bahwa ESP32 masih menahan penyalaan. Status relay berasal dari keluaran yang dilaporkan firmware; tidak ada sensor terpisah untuk memeriksa kontak fisik relay.

## Pemetaan pin ESP32

Acuan: bagian `PIN` pada [firmware aktif](terminal_pintar/terminal_pintar.ino#L106-L120). Nomor di bawah adalah **GPIO ESP32**. Arah sinyal dibaca dari sisi ESP32. Posisi kaki pada papan perlu dicocokkan dengan label dan diagram varian board yang digunakan.

| GPIO | Komponen dan sinyal | Arah | Variabel firmware | Fungsi |
| ---: | --- | --- | --- | --- |
| 25 | Relay colokan 1 | Keluar | `PIN_RELAY[0]` | Kendali kanal 1, aktif `HIGH`. |
| 26 | Relay colokan 2 | Keluar | `PIN_RELAY[1]` | Kendali kanal 2, aktif `HIGH`. |
| 27 | Relay colokan 3 | Keluar | `PIN_RELAY[2]` | Kendali kanal 3, aktif `HIGH`. |
| 33 | Relay colokan 4 | Keluar | `PIN_RELAY[3]` | Kendali kanal 4, aktif `HIGH`. |
| 4 | Data/DQ empat DS18B20 | Dua arah | `PIN_ONEWIRE` | Satu jalur 1-Wire bersama untuk seluruh probe suhu. |
| 16 | RX ESP32 ← TX PZEM | Masuk | `PIN_PZEM_RX` | Menerima data pengukuran melalui UART2 (`Serial2`). |
| 17 | TX ESP32 → RX PZEM | Keluar | `PIN_PZEM_TX` | Mengirim permintaan pembacaan melalui UART2. |
| 23 | Buzzer | Keluar | `PIN_BUZZER` | Sinyal `HIGH` mengaktifkan bunyi peringatan lokal. |
| 2 | LED biru bawaan | Keluar | `PIN_LED_BIRU` | Berkedip saat mencari atau menyambung Wi-Fi, menyala saat terhubung, padam saat menunggu percobaan berikutnya. |

LED biru menunjukkan status **Wi-Fi**. Periksa status broker dan waktu telemetri di Ringkasan untuk memastikan data mencapai aplikasi.

> **Keselamatan:** tabel ini menjelaskan sinyal logika firmware. Tegangan catu, penyesuaian level sinyal, isolasi, sambungan kontak relay dan kapasitas beban harus diperiksa pada modul dan rangkaian fisik. Jangan menghubungkan tegangan PLN ke GPIO. Lepaskan sumber PLN dan semua beban sebelum memeriksa rangkaian atau mengunggah firmware. Relay dapat aktif kembali secara otomatis setelah ESP32 menyala.

### Hubungan sensor suhu dengan colokan

Keempat DS18B20 berbagi GPIO 4. Firmware membaca sensor berdasarkan urutan alamat 1-Wire. Letak probe di terminal tidak otomatis menentukan urutan tersebut. Pemetaan awal `SENSOR_COLOKAN = {0, 1, 2, 3}` mengasumsikan hubungan berikut:

| Label serial | Indeks sensor | Colokan yang diawasi | GPIO relay terkait |
| --- | ---: | ---: | ---: |
| `T1` | 0 | 1 | 25 |
| `T2` | 1 | 2 | 26 |
| `T3` | 2 | 3 | 27 |
| `T4` | 3 | 4 | 33 |

Untuk memeriksa pemetaan, lepaskan PLN dan seluruh beban, lalu gunakan USB saja. Buka Serial Monitor pada **115200 baud**. Periksa bahwa empat sensor terdeteksi saat boot. Hangatkan satu probe yang aman disentuh dengan jari, amati nilai `T1`–`T4` yang naik, lalu catat posisi fisiknya. Ulangi untuk semua probe, terutama setelah mengganti sensor.

**Jika urutan berbeda:** firmware memakai `SENSOR_COLOKAN` untuk memilih relay yang dikunci, tetapi mengirim daftar suhu `t[]` sesuai urutan pembacaan sensor. Aplikasi memberi label colokan berdasarkan urutan `t[]`. Pastikan posisi probe, label tampilan dan relay yang dilindungi cocok sebelum terminal digunakan.

## Cara kerja proteksi

Nilai berikut berasal dari [parameter awal firmware](terminal_pintar/terminal_pintar.ino#L122-L159). ESP32 memuat kembali batas, prioritas dan izin saklar yang sudah disimpan di memori nonvolatil. Periksa nilai aktif di **Pengaturan**.

| Parameter | Nilai awal | Perilaku |
| --- | --- | --- |
| Batas daya total | 900 W | Pengaturan aplikasi menerima 50–2.000 W. Rentang pengaturan tidak menentukan kapasitas aman perangkat keras. |
| Batas suhu | 55 °C | Dapat diatur 40–80 °C. Suhu yang mencapai ambang mengunci relay terkait. |
| Selisih suhu untuk pemulihan | 10 °C | Dengan batas 55 °C, kunci panas dapat dilepas saat suhu valid turun ke 45 °C atau lebih rendah. |
| Prioritas colokan 1–4 | `[1, 2, 3, 4]` | Skala 1–9. Angka kecil lebih dipertahankan. |
| Jeda awal penyalaan | 5 detik | Firmware memulai dengan relay OFF, kemudian mengizinkan maksimal satu relay menyala per siklus proteksi. |
| Konfirmasi beban berlebih | 3 detik | Jika daya melebihi 1,5 kali batas, firmware melewati waktu konfirmasi saat mengevaluasi beban. |
| Jeda setelah pemutusan beban | 3 detik | Memberi waktu agar pembacaan daya stabil sebelum evaluasi berikutnya. |
| Jeda pemulihan beban | 30 detik hingga 5 menit | Jeda bertambah saat pemutusan berulang. Pemulihan memerlukan data valid dan kapasitas yang cukup. |

### Contoh: semua colokan aktif, batas 900 W

- **810 W:** aplikasi memperingatkan bahwa daya mencapai 90%. ESP32 belum perlu memutus beban berdasarkan daya.
- **900 W:** aplikasi menampilkan bahwa batas tercapai. Logika pemutusan di ESP32 memakai kondisi daya **lebih besar dari** batas.
- **990 W terus-menerus:** setelah konfirmasi sekitar tiga detik, ESP32 memutus colokan 4 dengan prioritas awal. Setelah jeda stabilisasi, ESP32 mengevaluasi daya lagi. Jika masih berlebih, urutannya dilanjutkan ke 3, 2, lalu 1 sesuai kanal yang masih aktif.
- **Daya kembali rendah:** ESP32 mendahulukan angka prioritas terkecil di antara colokan yang memenuhi syarat. Untuk memulihkan beban, daya saat ini ditambah 110% perkiraan beban yang akan kembali harus tetap di bawah batas. Perkiraan ini berasal dari penurunan daya total setelah pemutusan.

Jika angka prioritas sama, nomor colokan terbesar diputus dahulu dan nomor terkecil dinyalakan dahulu. Proteksi suhu tetap berlaku pada semua prioritas. Misalnya, jika probe colokan 1 mencapai 58 °C dengan ambang 55 °C, relay colokan 1 dikunci meskipun daya total hanya 330 W.

## Kode alarm ESP32

| Kode | Kondisi | Respons firmware |
| ---: | --- | --- |
| `0` | Normal | Tidak ada alarm aktif yang dilaporkan. |
| `1` | PZEM bermasalah | Anomali angka dapat langsung memicu alarm; jika sensor tidak merespons, ambangnya 10 kegagalan beruntun. Konfigurasi saat ini tidak memutus semua relay hanya karena kegagalan PZEM. |
| `2` | Sensor suhu bermasalah | Setelah 5 pembacaan gagal beruntun, firmware mengunci colokan yang diawasi sensor tersebut. |
| `3` | Beban berlebih | Setidaknya satu colokan yang masih diizinkan pengguna sedang diputus karena beban berlebih. |
| `4` | Suhu tinggi | Relay terkait dikunci. Buzzer panas tetap berbunyi meskipun opsi bisukan aktif. |

Jika beberapa kondisi terjadi bersamaan, firmware melaporkan kode aktif tertinggi. **Saat daya tidak dapat diukur dengan valid, jangan mengandalkan proteksi beban berlebih.** Aplikasi menampilkan `—` untuk data yang tidak tersedia. Riwayat grafik terputus jika nilai kosong atau jarak antarsampel mencapai enam detik.

## Energi dan biaya listrik

**Watt (W)** menyatakan daya saat pengukuran. **Kilowatt-jam (kWh)** menyatakan energi yang terpakai selama suatu interval. Sebagai contoh, beban konstan 500 W selama dua jam memakai 1 kWh.

- PZEM menyediakan energi kumulatif. ESP32 menyimpan nilai patokan hari dan bulan, lalu menghitung selisih dalam zona waktu WIB setelah jam tersinkronisasi.
- Untuk **pascabayar**, server mengalikan energi dengan tarif Rp/kWh yang diisi pengguna. Untuk **prabayar**, tarif efektif berasal dari nominal pembelian terakhir dibagi kWh yang diterima.
- Mulai tanggal 4, prediksi menggunakan rata-rata hari yang sudah selesai. Tarif baru atau pencatatan pembelian baru menghitung ulang estimasi periode berjalan.
- Indikator anggaran berubah kuning pada 75%. Peringatan muncul jika prediksi melampaui anggaran, pemakaian mencapai 90%, atau anggaran mencapai 100%. Peringatan biaya tidak mengubah relay maupun buzzer.

**Contoh:** pembelian Rp150.000 untuk 100 kWh menghasilkan tarif efektif Rp1.500/kWh. Jika terminal memakai 90 kWh bulan ini, estimasi biayanya Rp135.000. Dengan anggaran Rp150.000, aplikasi menampilkan **Anggaran hampir habis**.

Satu PZEM mengukur gabungan empat colokan. Sistem tidak dapat merinci kWh atau rupiah per colokan, menghitung beban di luar terminal, ataupun membaca saldo PLN seluruh rumah. Angka biaya adalah estimasi energi terminal berdasarkan tarif aktif.

## Pengujian dan batasan

| Hal yang ingin diperiksa | Cara memeriksa |
| --- | --- |
| Urutan pemutusan dan pemulihan | [Tes prioritas](tests/test_prioritas.cpp) mencakup urutan awal, urutan terbalik, prioritas sama dan kanal yang tidak tersedia. |
| Kewajaran pengukuran listrik | [Tes PZEM](tests/test_pzem.cpp) memeriksa rentang dan hubungan antara tegangan, arus dan daya. |
| Perhitungan biaya | [Tes biaya](tests/test_billing.py) memeriksa estimasi, anggaran, pembelian dan perubahan patokan energi. |
| Peringatan aplikasi tanpa beban fisik | Jalankan `.\Demo-Skenario.cmd`. Pilih `6` untuk daya, suhu dan biaya, atau `14` untuk biaya saja. Lab memakai MQTT dan SQLite sementara. |

Saat broker terputus, konfigurasi belum tersedia, atau telemetri berumur enam detik atau lebih, kendali melalui aplikasi terkunci. Kejadian selama jaringan putus dapat hilang dari riwayat. Alarm Android juga bergantung pada sesi pemantauan, koneksi dan izin notifikasi.

Demo membuktikan perilaku aplikasi terhadap data sintetis. Pemetaan kabel, kondisi kontak relay, akurasi sensor, isolasi dan kemampuan menahan beban memerlukan pemeriksaan fisik tersendiri. Prototipe ini tidak menggantikan pengaman instalasi listrik.

## Dokumen dan kode acuan

- [PANDUAN.md](PANDUAN.md) — instalasi, perintah Windows, reset token operator, emulator dan pemecahan masalah.
- [README.md](README.md) — gambaran proyek, pratinjau aplikasi dan cara mencoba.
- [Referensi teknis](docs/referensi.md) — penggunaan aplikasi, jaringan privat, autentikasi dan kontrak API.
- [Firmware utama](terminal_pintar/terminal_pintar.ino) — GPIO, sensor, kendali relay, Wi-Fi dan MQTT.
- [Prioritas](terminal_pintar/prioritas.h), [validasi PZEM](terminal_pintar/validasi_pzem.h) dan [perhitungan energi](terminal_pintar/energi_bulanan.h) — logika perangkat.
- [Pemantauan server](server/monitor.py), [estimasi biaya](server/billing.py) dan [peringatan aplikasi](app/lib/hazards.dart) — pemrosesan data setelah diterima dari ESP32.
