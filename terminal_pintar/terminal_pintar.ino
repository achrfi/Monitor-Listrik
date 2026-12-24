/*
  TERMINAL LISTRIK PINTAR - ESP32 (Arduino framework)  --  versi MQTT + aplikasi Flutter

  Fitur:
   - Ukur tegangan, arus, daya, kWh, frekuensi, faktor daya (PZEM-004T)
   - 4 relay (4 colokan) dengan PRIORITAS yang bisa diatur dari aplikasi
   - Beban > batas daya -> colokan dengan angka prioritas terbesar diputus dulu,
     tunggu pembacaan stabil, ukur ulang, putus berikutnya kalau masih lebih
   - Colokan yang diputus dipulihkan otomatis (angka prioritas terkecil dulu)
     kalau beban sudah aman, dengan jeda bertambah kalau berulang (backoff)
   - Proteksi suhu: 4 sensor DS18B20 (satu per colokan), dashboard menampilkan 1 suhu (yang tertinggi)
   - kWh bulan ini dan hari ini (energi_bulanan.h), rupiah dihitung di aplikasi
   - Buzzer lokal, pengaturan tersimpan di memori ESP32
   - SEMUA proteksi berjalan lokal (task terpisah), tetap bekerja saat Wi-Fi/MQTT putus

  Library (Library Manager): PubSubClient (Nick O'Leary), OneWire, DallasTemperature,
                             PZEM004Tv30 (Jakub Mandula)
  File pendamping: energi_bulanan.h, pilihan_wifi.h, prioritas.h, validasi_pzem.h dan mqtt_local.h

  ============================ TOPIK MQTT ============================
  Awalan  : terminalpintar/<DEVICE_ID>      (DEVICE_ID diisi di mqtt_local.h)

  ESP32 -> aplikasi (subscribe):
   <awalan>/status      "online" / "offline" (retained, offline otomatis lewat Last Will)
   <awalan>/telemetri   JSON tiap 2 detik:
        {"v":233.1,"i":0.52,"p":118.0,"e":12.345,"pf":0.98,"f":50.0,
         "suhu":31.5,                          <- SATU suhu untuk dashboard (tertinggi dari 4 sensor)
         "t":[30.1,31.5,29.8,30.2],            <- suhu tiap colokan (boleh diabaikan aplikasi)
         "kwh_bulan":3.21,"kwh_hari":0.42,"hari":17,"hari_bulan":31,
         "alarm":0,"status":"NORMAL","relay":[1,1,0,1],"rssi":-61}
        nilai yang tidak terbaca dikirim sebagai null
   <awalan>/konfig     JSON (retained, dikirim saat tersambung dan setiap ada perubahan):
        {"batas":900,"trip":55,"saklar":[1,1,1,1],"prio":[1,2,3,4],"mute":0}
   <awalan>/event      JSON {"kode":"overload|overheat|sensor_error|pzem_error","teks":"..."}  (tidak retained)

  Aplikasi -> ESP32 (publish, isi pesan = angka polos):
   <awalan>/set/batas       50-2000   (W)
   <awalan>/set/trip        40-80     (C)
   <awalan>/set/saklar/1..4 0 atau 1
   <awalan>/set/prio/1..4   1-9       (angka lebih besar diputus lebih dulu)
   <awalan>/set/mute        0 atau 1
   <awalan>/set/wifi        sesi daftar x 10 + nomor jaringan tersimpan (1..8)
   <awalan>/provision/wifi  tambah jaringan, biner lewat MQTT TLS, tidak retained

  alarm: 0 normal, 1 PZEM tidak terbaca, 2 sensor suhu bermasalah, 3 beban berlebih, 4 suhu tinggi
*/

// ===================== KONFIGURASI LOKAL =====================
#include "mqtt_local.h"  // Salin dari mqtt_local.example.h dan isi di komputer lokal.
// Daftar Wi-Fi (maks 8) diatur lewat Serial Monitor TANPA upload ulang, contoh:
//   wifi add NamaWifi SandiWifi  |  wifi list  |  wifi del NamaWifi  |  wifi scan  |  wifi status
// (untuk nama dan sandi yang mengandung spasi gunakan Atur-WiFi.cmd). Dahulukan pilihan
// USB atau jaringan terakhir yang berhasil masuk MQTT. WIFI_SSID/WIFI_PASS hanya dipakai
// sebagai jaringan bawaan kalau daftar masih kosong.

// ---- MQTT ----
#define MQTT_TLS 1

#define MAX_NETS 8
struct Net { char ssid[33]; char pass[65]; uint32_t brokerIp; };
Net     g_nets[MAX_NETS];
uint8_t g_netCount = 0;
void jaringanMuat();                       // didefinisikan di bagian WI-FI di bawah

// status mesin Wi-Fi (dijalankan tanpa memblokir, lihat wifiTugas)
enum { WS_TERHUBUNG = 0, WS_SCAN, WS_COBA, WS_JEDA, WS_SCANINFO };
uint8_t  wsState = WS_SCAN;
uint32_t wsMulai = 0;
int8_t   kandidat[MAX_NETS];
int32_t  kRssi[MAX_NETS];
uint8_t  jmlKandidat = 0, idxKandidat = 0;
volatile uint16_t g_wifiAlasan = 0;
String wifiPilihan;
String wifiTujuan;  // Hanya selama percobaan; simpan setelah MQTT privat tersambung.
uint32_t sesiWifi = 0;
int pindahWifi = -1;
uint8_t jaringanGagal = 0;
uint32_t sejakTanpaBroker = 0;
bool mdnsAktif = false;

// 1 = daya simulasi melalui serial untuk uji tanpa beban / tanpa PZEM
// 0 = daya asli dari PZEM
#define SIMULASI_DAYA 0

#include <WiFi.h>
#include <ESPmDNS.h>
#if MQTT_TLS
  #include <WiFiClientSecure.h>
#endif
#include <PubSubClient.h>
#include <OneWire.h>
#include <DallasTemperature.h>
#include <PZEM004Tv30.h>
#include <Preferences.h>
#include <esp_system.h>
#include <esp_random.h>
#include <esp_wifi.h>
#if __has_include(<esp_mac.h>)
  #include <esp_mac.h>
#endif
#include "energi_bulanan.h"
#include "pilihan_wifi.h"
#include "prioritas.h"
#include "validasi_pzem.h"

// ===================== PIN =====================
const uint8_t PIN_RELAY[4]    = {25, 26, 27, 33};
const bool    RELAY_AKTIF_LOW = false;  // modul relay Anda aktif HIGH (hasil uji)
const uint8_t PIN_BUZZER      = 23;
const bool    BUZZER_ON       = true;   // false = buzzer dimatikan total (untuk uji meja)
const uint8_t PIN_ONEWIRE     = 4;
const uint8_t PIN_PZEM_RX     = 16;     // ke TX PZEM
const uint8_t PIN_PZEM_TX     = 17;     // ke RX PZEM
const uint8_t PIN_LED_BIRU    = 2;      // LED biru bawaan board: kedip = sedang scan/menyambung Wi-Fi, nyala terus = tersambung

// Sensor suhu ke-0..3 mengawasi colokan nomor berapa (0 = colokan 1).
// Urutan sensor ditentukan alamat sensor, bukan posisi fisik. Cara memetakan: hangatkan satu
// sensor dengan jari, lihat T1..T4 di Serial Monitor mana yang naik, lalu atur angka di bawah.
// Contoh: kalau sensor yang menempel di colokan 3 ternyata muncul sebagai T1, tulis {2, ...}.
const uint8_t SENSOR_COLOKAN[4] = {0, 1, 2, 3};

// ===================== PARAMETER PROTEKSI =====================
const float    DEF_BATAS_W       = 900.0;   // batas daya awal (W)
const float    DEF_SUHU_TRIP     = 55.0;    // batas suhu awal (C)
const float    SUHU_HISTERESIS   = 10.0;    // colokan menyala lagi setelah suhu <= trip - ini
const float    LONJAKAN_FAKTOR   = 1.5;     // > batas x ini -> langsung potong tanpa menunggu
const uint32_t KONFIRMASI_MS     = 3000;    // beban harus melebihi batas selama ini baru dipotong
const uint32_t SETTLE_MS         = 3000;    // jeda menunggu PZEM stabil setelah ada perubahan
const uint32_t PULIH_DASAR_MS    = 30000;   // jeda dasar sebelum colokan diputus dipulihkan
const uint32_t PULIH_MAKS_MS     = 300000;  // jeda maksimum (5 menit)
const float    PULIH_MARGIN      = 1.10;    // pulihkan hanya jika sisa kapasitas >= beban perkiraan x ini
const uint32_t BOOT_TUNDA_MS     = 5000;    // tunggu sebelum relay boleh menyala setelah boot
const uint8_t  SENSOR_GAGAL_MAKS = 5;       // siklus gagal berturut-turut sebelum sensor dianggap rusak
const uint8_t  PZEM_GAGAL_MAKS   = 10;
const bool     POTONG_SAAT_SENSOR_RUSAK = true;   // fail-safe: colokan yang diawasi diputus
const bool     POTONG_SAAT_PZEM_RUSAK   = false;  // false = relay dibiarkan, hanya alarm

enum { ALARM_NONE = 0, ALARM_PZEM = 1, ALARM_SENSOR = 2, ALARM_BEBAN = 3, ALARM_PANAS = 4 };
enum { EV_OVERLOAD = 0, EV_OVERHEAT = 1, EV_SENSOR = 2, EV_PZEM = 3 };
const char* KODE_EVENT[4] = {"overload", "overheat", "sensor_error", "pzem_error"};

// ===================== OBJEK =====================
OneWire oneWire(PIN_ONEWIRE);
DallasTemperature sensorSuhu(&oneWire);
Preferences prefs;
#if MQTT_TLS
  WiFiClientSecure netClient;
#else
  WiFiClient netClient;
#endif
PubSubClient mqtt(netClient);

// ===================== DATA BERSAMA (task proteksi <-> loop) =====================
volatile float   g_batasDaya = DEF_BATAS_W;
volatile float   g_suhuTrip  = DEF_SUHU_TRIP;
volatile bool    g_userOn[4] = {true, true, true, true};
volatile uint8_t g_prio[4]   = {1, 2, 3, 4};     // default: colokan 4 diputus dulu
volatile bool    g_resetShed[4] = {false, false, false, false};
volatile bool    g_mute = false;
volatile bool    g_dirty = false;                // ada pengaturan berubah -> simpan ke memori
volatile bool    g_konfigBaru = true;            // ada pengaturan berubah -> kirim ulang topik konfig
volatile float   g_simP = 0;

volatile float   g_V = NAN, g_I = NAN, g_P = NAN, g_E = NAN, g_F = NAN, g_PF = NAN;
volatile float   g_T[4] = {NAN, NAN, NAN, NAN};
volatile float   g_Tmaks = NAN;                  // satu angka suhu untuk dashboard
volatile bool    g_relayOn[4] = {false, false, false, false};
volatile uint8_t g_alarm = ALARM_NONE;

struct EventMsg { char kode[16]; char teks[96]; };
QueueHandle_t antrianEvent;

// ===================== STATE INTERNAL TASK PROTEKSI =====================
bool     shed[4]            = {false, false, false, false};   // diputus karena overload
bool     kunciPanas[4]      = {false, false, false, false};   // diputus karena suhu / sensor rusak
bool     panasSuhu[4]       = {false, false, false, false};   // kunci karena suhu benar-benar tinggi
float    estBeban[4]        = {0, 0, 0, 0};                   // perkiraan beban tiap colokan (W)
uint32_t pulihSetelah[4]    = {0, 0, 0, 0};
uint8_t  streak[4]          = {0, 0, 0, 0};
uint8_t  gagalSensor[4]     = {0, 0, 0, 0};
bool     sensorRusak[4]     = {false, false, false, false};
uint8_t  gagalPzem          = 0;
bool     pzemRusak          = false;
uint32_t settleSampai       = 0;
uint32_t mulaiOver          = 0;
uint32_t terakhirOverload   = 0;
bool     overTerkonfirmasi  = false;
int      pendingIdx         = -1;
float    pSebelum           = 0;
uint32_t terakhirEvent[4]   = {0, 0, 0, 0};

// ===================== FUNGSI BANTU =====================
void setRelay(uint8_t i, bool nyala) {
  g_relayOn[i] = nyala;
  digitalWrite(PIN_RELAY[i], (nyala == RELAY_AKTIF_LOW) ? LOW : HIGH);
}

void kirimEvent(uint8_t jenis, const char* teks, uint32_t now) {
  if (terakhirEvent[jenis] != 0 && now - terakhirEvent[jenis] < 60000) return;  // anti-banjir
  terakhirEvent[jenis] = now;
  EventMsg e;
  strncpy(e.kode, KODE_EVENT[jenis], sizeof(e.kode));  e.kode[sizeof(e.kode) - 1] = 0;
  strncpy(e.teks, teks, sizeof(e.teks));               e.teks[sizeof(e.teks) - 1] = 0;
  xQueueSend(antrianEvent, &e, 0);
}

void muatPengaturan() {
  prefs.begin("terminal", false);
  g_batasDaya = prefs.getFloat("batas", DEF_BATAS_W);
  g_suhuTrip  = prefs.getFloat("trip", DEF_SUHU_TRIP);
  jaringanMuat();
  for (int i = 0; i < 4; i++) {
    char k[8];
    snprintf(k, sizeof(k), "p%d", i);  g_prio[i]   = prefs.getUChar(k, g_prio[i]);
    snprintf(k, sizeof(k), "o%d", i);  g_userOn[i] = prefs.getBool(k, true);
  }
}

void simpanPengaturan() {
  prefs.putFloat("batas", g_batasDaya);
  prefs.putFloat("trip", g_suhuTrip);
  for (int i = 0; i < 4; i++) {
    char k[8];
    snprintf(k, sizeof(k), "p%d", i);  prefs.putUChar(k, g_prio[i]);
    snprintf(k, sizeof(k), "o%d", i);  prefs.putBool(k, g_userOn[i]);
  }
}

// Hanya pertimbangkan colokan yang aman dipulihkan.
int pilihPulih(uint32_t now, float P, float batas) {
  bool kandidat[4] = {};
  for (int i = 0; i < 4; i++) {
    if (!shed[i] || !g_userOn[i] || kunciPanas[i]) continue;
    if ((int32_t)(now - pulihSetelah[i]) < 0) continue;
    if (!(P + estBeban[i] * PULIH_MARGIN < batas)) continue;
    kandidat[i] = true;
  }
  return pilihColokan(g_prio, kandidat, AksiColokan::Nyala);
}

void naikkanAlarm(uint8_t &alarm, uint8_t level) { if (level > alarm) alarm = level; }

// ===================== SATU SIKLUS PROTEKSI (1 detik) =====================
void siklusProteksi(uint32_t now) {
  char buf[96];

  // reset manual dari aplikasi (saklar colokan diubah)
  for (int i = 0; i < 4; i++) {
    if (g_resetShed[i]) {
      shed[i] = false; streak[i] = 0; pulihSetelah[i] = 0;
      g_resetShed[i] = false;
    }
  }

  // ---------- 1. SUHU (4 sensor) ----------
  float tMaks = NAN;
  for (uint8_t s = 0; s < 4; s++) {
    float t = sensorSuhu.getTempCByIndex(s);          // hasil konversi siklus sebelumnya
    bool valid = (t > -50.0f && t < 125.0f && t != 85.0f);  // 85.0 = nilai awal sensor (belum mengukur)
    uint8_t o = SENSOR_COLOKAN[s];
    if (valid) {
      gagalSensor[s] = 0;
      sensorRusak[s] = false;
      g_T[s] = t;
      if (isnan(tMaks) || t > tMaks) tMaks = t;
      if (t >= g_suhuTrip) {
        if (!panasSuhu[o]) {
          snprintf(buf, sizeof(buf), "Suhu colokan %d %.1f C (batas %.0f). Colokan diputus.", o + 1, t, (float)g_suhuTrip);
          kirimEvent(EV_OVERHEAT, buf, now);
        }
        kunciPanas[o] = true;
        panasSuhu[o]  = true;
      } else if (t <= g_suhuTrip - SUHU_HISTERESIS) {
        kunciPanas[o] = false;
        panasSuhu[o]  = false;
      }
    } else {
      if (gagalSensor[s] < 255) gagalSensor[s]++;
      if (gagalSensor[s] >= SENSOR_GAGAL_MAKS) {
        if (!sensorRusak[s]) {
          snprintf(buf, sizeof(buf), "Sensor suhu %d tidak terbaca. Periksa kabel.", s + 1);
          kirimEvent(EV_SENSOR, buf, now);
        }
        sensorRusak[s] = true;
        g_T[s] = NAN;
        if (POTONG_SAAT_SENSOR_RUSAK) kunciPanas[o] = true;
      }
    }
  }
  g_Tmaks = tMaks;                    // NAN kalau tidak ada satu pun sensor yang terbaca
  sensorSuhu.requestTemperatures();   // mulai konversi untuk siklus berikutnya (tidak menunggu)

  // ---------- 2. DAYA ----------
  float Vt, Ia = NAN, P = NAN, En = NAN, Frek = NAN, Pf = NAN;
#if SIMULASI_DAYA
  P = g_simP; Vt = 220.0f; Ia = P / 220.0f; En = NAN; Frek = 50.0f; Pf = 1.0f;
  const bool dayaOK = true, pzemOK = true;
#else
  // Konstruktor membuka UART. Jalankan sekali setelah Serial2 siap, bukan saat init global.
  static PZEM004Tv30 pzem(Serial2, PIN_PZEM_RX, PIN_PZEM_TX);
  // voltage() meminta seluruh register. Setelah gagal, getter lain masih bisa
  // mengembalikan cache selama 200 ms, termasuk nol sebelum respons pertama.
  Vt = pzem.voltage();
  if (isfinite(Vt) && Vt > 0) {
    Ia = pzem.current(); P = pzem.power();
    En = pzem.energy(); Frek = pzem.frequency(); Pf = pzem.pf();
  }
  const bool dayaOK = dayaPzemValid(Vt, Ia, P);
  const bool pzemOK = dayaOK && dataPzemValid(En, Frek, Pf);
#endif
  static bool anomaliSebelumnya = false;
  const bool anomali = !pzemOK && isfinite(P) && isfinite(Ia) && isfinite(Vt);
  if (pzemOK) {
    if (gagalPzem > 0) Serial.println("[PZEM] pembacaan kembali valid");
    gagalPzem = 0; pzemRusak = false;
    g_V = Vt; g_I = Ia; g_P = P; g_E = En; g_F = Frek; g_PF = Pf;
    energiUpdate(En);                 // kWh bulan ini / hari ini (abaikan kalau En = NAN)
  } else {
    // Catat juga angka rusak yang muncul saat PZEM baru kembali dari kondisi mati.
    if (gagalPzem == 0 || (anomali && !anomaliSebelumnya))
      Serial.printf("[PZEM] data tidak valid: RX=%u TX=%u V=%.1f I=%.3f P=%.1f Hz=%.1f PF=%.2f kWh=%.3f\n",
                    PIN_PZEM_RX, PIN_PZEM_TX, Vt, Ia, P, Frek, Pf, En);
    // Jangan tampilkan sampel sebelumnya sebagai pengukuran terkini.
    g_V = NAN; g_I = NAN; g_P = NAN; g_E = NAN; g_F = NAN; g_PF = NAN;
    g_kwhHari = NAN; g_kwhBulan = NAN;
    if (gagalPzem < 255) gagalPzem++;
    if (anomali || gagalPzem >= PZEM_GAGAL_MAKS) {
      if (!pzemRusak) kirimEvent(EV_PZEM, "PZEM tidak terbaca. Proteksi daya tidak aktif.", now);
      pzemRusak = true;
    }
  }
  anomaliSebelumnya = anomali;
  bool kunciSemua = pzemRusak && POTONG_SAAT_PZEM_RUSAK;

  // ---------- 3. OVERLOAD + PRIORITAS ----------
  float batas = g_batasDaya;
  bool menunggu = (int32_t)(now - settleSampai) < 0;

  // Daya yang masuk akal tetap dapat memicu proteksi meski data tambahan
  // (kWh, Hz, PF) gagal. Pemulihan perlu satu sampel lengkap.
  if (dayaOK && !menunggu) {
    if (pendingIdx >= 0) {                       // hitung perkiraan beban colokan yang baru diputus
      estBeban[pendingIdx] = max(0.0f, pSebelum - P);
      pendingIdx = -1;
    }
    if (P > batas) {
      terakhirOverload = now;
      if (mulaiOver == 0) mulaiOver = now;
      if (P > batas * LONJAKAN_FAKTOR || overTerkonfirmasi || (now - mulaiOver) >= KONFIRMASI_MS) {
        overTerkonfirmasi = true;
        int idx = pilihColokan(g_prio, g_relayOn, AksiColokan::Putus);
        if (idx >= 0) {
          shed[idx] = true;
          if (streak[idx] < 8) streak[idx]++;
          uint32_t jeda = PULIH_DASAR_MS << (streak[idx] - 1);
          if (jeda > PULIH_MAKS_MS) jeda = PULIH_MAKS_MS;
          pulihSetelah[idx] = now + jeda;
          pSebelum = P;
          pendingIdx = idx;
          settleSampai = now + SETTLE_MS;
          snprintf(buf, sizeof(buf), "Beban %.0f W melebihi batas %.0f W. Colokan %d diputus.", P, batas, idx + 1);
          kirimEvent(EV_OVERLOAD, buf, now);
        }
      }
    } else {
      mulaiOver = 0;
      overTerkonfirmasi = false;
      if (terakhirOverload != 0 && (now - terakhirOverload) > 600000) {   // 10 menit aman -> reset backoff
        for (int i = 0; i < 4; i++) streak[i] = 0;
      }
      int pulih = pzemOK ? pilihPulih(now, P, batas) : -1;
      if (pulih >= 0) {
        shed[pulih] = false;
        settleSampai = now + SETTLE_MS;
      }
    }
  }

  // ---------- 4. TERAPKAN KE RELAY ----------
  bool izin[4];
  for (int i = 0; i < 4; i++) izin[i] = g_userOn[i] && !shed[i] && !kunciPanas[i] && !kunciSemua;

  for (int i = 0; i < 4; i++) if (!izin[i] && g_relayOn[i]) setRelay(i, false);   // matikan langsung

  if (now >= BOOT_TUNDA_MS) {  // nyalakan satu per siklus, angka terkecil dulu
    bool kandidat[4];
    for (int i = 0; i < 4; i++) {
      kandidat[i] = izin[i] && !g_relayOn[i];
    }
    int nyalakan = pilihColokan(g_prio, kandidat, AksiColokan::Nyala);
    if (nyalakan >= 0) setRelay(nyalakan, true);
  }

  // ---------- 5. TENTUKAN ALARM ----------
  uint8_t alarm = ALARM_NONE;
  if (pzemRusak) naikkanAlarm(alarm, ALARM_PZEM);
  for (int s = 0; s < 4; s++) if (sensorRusak[s]) naikkanAlarm(alarm, ALARM_SENSOR);
  for (int i = 0; i < 4; i++) if (shed[i] && g_userOn[i]) naikkanAlarm(alarm, ALARM_BEBAN);
  for (int i = 0; i < 4; i++) if (panasSuhu[i]) naikkanAlarm(alarm, ALARM_PANAS);
  g_alarm = alarm;

  Serial.printf("P=%.1fW V=%.1f I=%.3f T1=%.1f T2=%.1f T3=%.1f T4=%.1f relay=%d%d%d%d alarm=%u batas=%.0f kWhBln=%.3f\n",
                (float)g_P, (float)g_V, (float)g_I,
                (float)g_T[0], (float)g_T[1], (float)g_T[2], (float)g_T[3],
                (int)g_relayOn[0], (int)g_relayOn[1], (int)g_relayOn[2], (int)g_relayOn[3],
                (unsigned)g_alarm, (float)g_batasDaya, (float)g_kwhBulan);
}

// ===================== BUZZER (tanpa delay) =====================
void updateBuzzer(uint32_t now) {
  bool bunyi = false;
  switch (g_alarm) {
    case ALARM_PANAS:  bunyi = (now % 200) < 100;  break;                 // cepat, tidak bisa dibisukan
    case ALARM_BEBAN:  bunyi = !g_mute && ((now % 1000) < 200); break;
    case ALARM_SENSOR: bunyi = !g_mute && ((now % 5000) < 100); break;
    case ALARM_PZEM:   bunyi = !g_mute && ((now % 5000) < 100); break;
    default: break;
  }
  if (!BUZZER_ON) bunyi = false;
  digitalWrite(PIN_BUZZER, bunyi ? HIGH : LOW);
}

// ===================== TASK PROTEKSI (jalan terus, tidak bergantung Wi-Fi) =====================
void taskProteksi(void*) {
  uint32_t terakhir = 0;
  for (;;) {
    uint32_t now = millis();
    if (now - terakhir >= 1000) {
      terakhir = now;
      siklusProteksi(now);
    }
    updateBuzzer(now);
    vTaskDelay(pdMS_TO_TICKS(20));
  }
}

// ===================== MQTT =====================
char tAwalan[64], tStatus[72], tTelemetri[72], tKonfig[72], tEvent[72], tSet[72];
char tTambahWifi[80];
bool bolehTambahWifi = false;

void siapkanTopik() {
  snprintf(tAwalan,    sizeof(tAwalan),    "terminalpintar/%s", DEVICE_ID);
  snprintf(tStatus,    sizeof(tStatus),    "%s/status",    tAwalan);
  snprintf(tTelemetri, sizeof(tTelemetri), "%s/telemetri", tAwalan);
  snprintf(tKonfig,    sizeof(tKonfig),    "%s/konfig",    tAwalan);
  snprintf(tEvent,     sizeof(tEvent),     "%s/event",     tAwalan);
  snprintf(tSet,       sizeof(tSet),       "%s/set/",      tAwalan);
  snprintf(tTambahWifi, sizeof(tTambahWifi), "%s/provision/wifi", tAwalan);
}

// angka -> teks JSON ("null" kalau NAN)
String ang(float v, int desimal) {
  if (isnan(v)) return String("null");
  return String(v, desimal);
}

const char* teksStatus(uint8_t a) {
  switch (a) {
    case ALARM_PANAS:  return "SUHU TINGGI - colokan diputus";
    case ALARM_BEBAN:  return "BEBAN BERLEBIH - ada colokan diputus";
    case ALARM_SENSOR: return "SENSOR SUHU BERMASALAH";
    case ALARM_PZEM:   return "PZEM TIDAK TERBACA";
    default:           return "NORMAL";
  }
}

void sesiWifiBaru() {
  sesiWifi = 1U + esp_random() % 200000000U;
  g_konfigBaru = true;
}

void kirimKonfig() {
  String j; j.reserve(720);
  j += "{\"batas\":";  j += ang(g_batasDaya, 0);
  j += ",\"trip\":";   j += ang(g_suhuTrip, 0);
  j += ",\"saklar\":[";
  for (int i = 0; i < 4; i++) { if (i) j += ','; j += g_userOn[i] ? '1' : '0'; }
  j += "],\"prio\":[";
  for (int i = 0; i < 4; i++) { if (i) j += ','; j += (int)g_prio[i]; }
  j += "],\"mute\":"; j += g_mute ? '1' : '0';
  int aktif = indeksWifi(WiFi.SSID());
  if (aktif >= 0 && sesiWifi) {
    // SSID sebagai heksadesimal agar byte tanda kutip dan karakter khusus aman di JSON.
    const char* hex = "0123456789abcdef";
    j += ",\"wifi\":{\"session\":"; j += sesiWifi;
    j += ",\"current\":"; j += aktif + 1;
    if (bolehTambahWifi) j += ",\"add\":true";
    j += ",\"ssids\":[";
    for (int i = 0; i < g_netCount; i++) {
      if (i) j += ',';
      j += '"';
      for (const char* s = g_nets[i].ssid; *s; s++) {
        uint8_t b = (uint8_t)*s;
        j += hex[b >> 4]; j += hex[b & 15];
      }
      j += '"';
    }
    j += "]}";
  }
  j += '}';
  mqtt.publish(tKonfig, j.c_str(), true);      // retained: aplikasi yang baru dibuka langsung dapat nilai terakhir
  g_konfigBaru = false;
}

void kirimTelemetri() {
  String j; j.reserve(420);
  j += "{\"v\":";  j += ang(g_V, 1);
  j += ",\"i\":";  j += ang(g_I, 3);
  j += ",\"p\":";  j += ang(g_P, 1);
  j += ",\"e\":";  j += ang(g_E, 3);
  j += ",\"pf\":"; j += ang(g_PF, 2);
  j += ",\"f\":";  j += ang(g_F, 1);
  j += ",\"suhu\":"; j += ang(g_Tmaks, 1);
  j += ",\"t\":[";
  for (int i = 0; i < 4; i++) { if (i) j += ','; j += ang(g_T[i], 1); }
  j += "],\"kwh_bulan\":"; j += ang(g_kwhBulan, 3);
  j += ",\"kwh_hari\":";   j += ang(g_kwhHari, 3);
  j += ",\"hari\":";       j += (int)g_hariKe;
  j += ",\"hari_bulan\":"; j += (int)g_hariDlmBulan;
  j += ",\"alarm\":";      j += (int)g_alarm;
  j += ",\"status\":\"";   j += teksStatus(g_alarm);
  j += "\",\"relay\":[";
  for (int i = 0; i < 4; i++) { if (i) j += ','; j += g_relayOn[i] ? '1' : '0'; }
  j += "],\"rssi\":";      j += (int)WiFi.RSSI();
  j += '}';
  mqtt.publish(tTelemetri, j.c_str(), false);
}

// pesan masuk dari aplikasi: <awalan>/set/...
void onMqttPesan(char* topic, byte* payload, unsigned int len) {
  if (strcmp(topic, tTambahWifi) == 0) {
    if (bolehTambahWifi && wsState == WS_TERHUBUNG &&
        tambahWifi(prefs, g_nets, g_netCount, sesiWifi, payload, len)) {
      sesiWifiBaru();  // Hanya gaungkan nama. Jangan putuskan Wi-Fi aktif.
    }
    memset(payload, 0, len);
    return;
  }
  size_t pjg = strlen(tSet);
  if (strncmp(topic, tSet, pjg) != 0) return;
  const char* sub = topic + pjg;
  if (strcmp(sub, "wifi") == 0) {
    int idx = slotWifi(payload, len, sesiWifi, g_netCount);
    if (idx >= 0 && wsState == WS_TERHUBUNG && WiFi.SSID() != g_nets[idx].ssid) {
      pindahWifi = idx;
      sesiWifi = 0;
    }
    return;
  }
  char val[24];
  unsigned int n = len < sizeof(val) - 1 ? len : sizeof(val) - 1;
  memcpy(val, payload, n); val[n] = 0;
  float f = atof(val);
  int   v = atoi(val);
  int   i = 0;

  if (strcmp(sub, "batas") == 0)      { g_batasDaya = constrain(f, 50.0f, 2000.0f); g_dirty = true; }
  else if (strcmp(sub, "trip") == 0)  { g_suhuTrip  = constrain(f, 40.0f, 80.0f);   g_dirty = true; }
  else if (strcmp(sub, "mute") == 0)  { g_mute = (v != 0); }
  else if (sscanf(sub, "saklar/%d", &i) == 1 && i >= 1 && i <= 4) {
    g_userOn[i - 1] = (v != 0); g_resetShed[i - 1] = true; g_dirty = true;
  } else if (sscanf(sub, "prio/%d", &i) == 1 && i >= 1 && i <= 4) {
    g_prio[i - 1] = (uint8_t)constrain(v, 1, 9); g_dirty = true;
  } else {
    return;
  }
  g_konfigBaru = true;                          // gaungkan nilai baru supaya semua aplikasi sinkron
}

// IP hanya petunjuk rute. TLS selalu memeriksa nama laptop dan CA privat.
int indeksWifi(const String& ssid) {
  for (int i = 0; i < g_netCount; ++i) if (ssid == g_nets[i].ssid) return i;
  return -1;
}

// Simpan nama, bukan indeks: urutan daftar dapat berubah saat jaringan dihapus.
void ingatWifi(const String& ssid) {
  if (wifiPilihan == ssid) return;
  if (!ssid.length()) {
    prefs.remove("wifiPref");
  } else if (!prefs.putString("wifiPref", ssid)) {
    Serial.println("[WiFi] gagal menyimpan prioritas di NVS");
  }
  wifiPilihan = ssid;
}

void ingatBroker(int idx, IPAddress ip) {
  if (idx < 0 || g_nets[idx].brokerIp == (uint32_t)ip) return;
  g_nets[idx].brokerIp = (uint32_t)ip;
  char key[8];
  snprintf(key, sizeof(key), "ni%d", idx);
  prefs.putUInt(key, g_nets[idx].brokerIp);
}

bool bukaBroker() {
  static bool cariUlang = false;
  int idx = indeksWifi(WiFi.SSID());
  IPAddress ip(idx < 0 ? 0U : g_nets[idx].brokerIp);
  uint32_t mask = (uint32_t)WiFi.subnetMask();
  if (cariUlang || !((uint32_t)ip) ||
      (((uint32_t)ip ^ (uint32_t)WiFi.localIP()) & mask)) {
    if (!mdnsAktif) mdnsAktif = MDNS.begin(DEVICE_ID);
    String nama(MQTT_HOST);
    if (nama.endsWith(".local")) nama.remove(nama.length() - 6);
    IPAddress hasil = mdnsAktif ? MDNS.queryHost(nama, 1200) : IPAddress();
    if ((uint32_t)hasil) ip = hasil;
  }
  cariUlang = false;
  if (!(uint32_t)ip || (((uint32_t)ip ^ (uint32_t)WiFi.localIP()) & mask)) {
    Serial.println("[MQTT] laptop belum ditemukan; gunakan Pakai Wi-Fi laptop via USB");
    return false;
  }
  Serial.printf("[MQTT] TLS ke %s:%u\n", ip.toString().c_str(), MQTT_PORT);
  if (!netClient.connect(ip, MQTT_PORT, MQTT_HOST, MQTT_CA, nullptr, nullptr)) {
    cariUlang = true;
    Serial.println("[MQTT] koneksi TCP/TLS gagal");
    return false;
  }
  ingatBroker(idx, ip);
  return true;
}

void mqttTugas(uint32_t now) {
  static uint32_t tCoba = 0;
  if (WiFi.status() != WL_CONNECTED || wsState != WS_TERHUBUNG) return;

  if (!mqtt.connected()) {
    // Sinyal kuat belum tentu berarti laptop bisa dijangkau di jaringan ini.
    if (g_netCount > 1 && now - sejakTanpaBroker >= 45000) {
      int idx = indeksWifi(WiFi.SSID());
      if (idx >= 0) jaringanGagal |= 1U << idx;
      wifiTujuan = "";
      mulaiSiklusWifi();
      return;
    }
    if (now - tCoba < 5000) return;
    tCoba = now;
    if (time(nullptr) < 1704067200) {
      Serial.println("[MQTT] menunggu waktu NTP untuk verifikasi TLS");
      return;
    }
    if (!bukaBroker()) return;
    bool ok;
    if (strlen(MQTT_USER) > 0) ok = mqtt.connect(DEVICE_ID, MQTT_USER, MQTT_PASS, tStatus, 1, true, "offline");
    else                       ok = mqtt.connect(DEVICE_ID, NULL, NULL, tStatus, 1, true, "offline");
    if (!ok) { netClient.stop(); Serial.printf("[MQTT] gagal, kode = %d\n", mqtt.state()); return; }
    jaringanGagal = 0;
    wifiTujuan = "";
    ingatWifi(WiFi.SSID());
    sesiWifiBaru();
    Serial.println("[MQTT] TERSAMBUNG");
    char sub[80];
    snprintf(sub, sizeof(sub), "%s#", tSet);
    mqtt.subscribe(sub);
    bolehTambahWifi = MQTT_TLS && strlen(MQTT_USER) && strlen(MQTT_PASS) &&
                      mqtt.subscribe(tTambahWifi, 0);
    mqtt.publish(tStatus, "online", true);
    g_konfigBaru = true;
    return;
  }
  sejakTanpaBroker = now;
  mqtt.loop();
  // Tunggu callback selesai sebelum menutup koneksi; jangan ulangi setelah putus.
  if (pindahWifi >= 0) {
    int idx = pindahWifi;
    pindahWifi = -1;
    if (!mqtt.connected()) return;
    wifiTujuan = g_nets[idx].ssid;
    jaringanGagal = 0;
    mqtt.publish(tStatus, "offline", true);
    mqtt.disconnect();
    mulaiSiklusWifi();
  }
}

// ===================== WI-FI (dengan perbaikan MAC board klon) =====================
// Urutan ini WAJIB dipertahankan: radio dimatikan -> set MAC -> radio dinyalakan.
// Kalau esp_base_mac_addr_set dipanggil saat radio sudah jalan, MAC tidak berlaku
// dan router menolak koneksi (alasan putus = 2).
void naikkanWifiDenganMac() {
  WiFi.mode(WIFI_OFF);
  delay(600);
  esp_base_mac_addr_set(BOARD_MAC);
  WiFi.mode(WIFI_STA);
  delay(400);
  esp_wifi_set_mac(WIFI_IF_STA, BOARD_MAC);
  WiFi.setSleep(false);
  WiFi.setAutoReconnect(false);           // sambung-ulang diatur sendiri oleh wifiTugas()
  Serial.printf("[WiFi] MAC dipakai: %s\n", WiFi.macAddress().c_str());
}

// ---- daftar jaringan tersimpan (memori Preferences, bertahan setelah mati listrik) ----
void jaringanSimpan() {
  wifiTujuan = "";
  sesiWifiBaru();
  prefs.putUChar("nc", g_netCount);
  for (uint8_t i = 0; i < g_netCount; i++) {
    char k[8];
    snprintf(k, sizeof(k), "ns%d", i);  prefs.putString(k, g_nets[i].ssid);
    snprintf(k, sizeof(k), "np%d", i);  prefs.putString(k, g_nets[i].pass);
    snprintf(k, sizeof(k), "ni%d", i);  prefs.putUInt(k, g_nets[i].brokerIp);
  }
}

void jaringanMuat() {
  g_netCount = 0;
  uint8_t n = prefs.getUChar("nc", 0);
  if (n > MAX_NETS) n = MAX_NETS;
  for (uint8_t i = 0; i < n; i++) {
    char k[8];
    snprintf(k, sizeof(k), "ns%d", i);  String s = prefs.getString(k, "");
    snprintf(k, sizeof(k), "np%d", i);  String p = prefs.getString(k, "");
    if (s.length() == 0) continue;
    strlcpy(g_nets[g_netCount].ssid, s.c_str(), sizeof(g_nets[0].ssid));
    strlcpy(g_nets[g_netCount].pass, p.c_str(), sizeof(g_nets[0].pass));
    snprintf(k, sizeof(k), "ni%d", i);
    g_nets[g_netCount].brokerIp = prefs.getUInt(k, 0);
    g_netCount++;
  }
  // daftar kosong: pakai jaringan lama (perintah "wifi <nama> <sandi>" versi sebelumnya) atau bawaan kode
  if (g_netCount == 0) {
    String s = prefs.getString("ssid", WIFI_SSID);
    String p = prefs.getString("wpass", WIFI_PASS);
    if (s.length() > 0 && s != "ISI_NAMA_WIFI") {
      strlcpy(g_nets[0].ssid, s.c_str(), sizeof(g_nets[0].ssid));
      strlcpy(g_nets[0].pass, p.c_str(), sizeof(g_nets[0].pass));
      g_netCount = 1;
    }
  }
  String pilihan = prefs.getString("wifiPref", "");
  if (indeksWifi(pilihan) >= 0) wifiPilihan = pilihan;
}

void jaringanCetak() {
  Serial.printf(">> %d jaringan tersimpan (maks %d):\n", g_netCount, MAX_NETS);
  for (uint8_t i = 0; i < g_netCount; i++)
    Serial.printf("   %d. %s  (sandi %d karakter)\n", i + 1, g_nets[i].ssid, (int)strlen(g_nets[i].pass));
  if (g_netCount == 0) Serial.println("   (kosong) tambah dengan:  wifi add <nama> <sandi>");
}

// buang tanda kutip di awal/akhir kalau ikut terketik, mis. "saha" -> saha
void buangKutip(char* s) {
  size_t n = strlen(s);
  if (n >= 2 && (s[0] == '"' || s[0] == '\'') && s[n - 1] == s[0]) {
    memmove(s, s + 1, n - 2);
    s[n - 2] = 0;
  }
}

// ---- mesin status Wi-Fi: scan -> prioritas tersimpan -> alternatif -> jeda -> ulang ----
const uint32_t WIFI_COBA_MS = 12000;      // batas waktu menunggu satu percobaan sambung
const uint32_t WIFI_JEDA_MS = 10000;      // istirahat sebelum scan ulang kalau semua gagal

void mulaiSiklusWifi() {
  netClient.stop();
  WiFi.disconnect(false, false);
  WiFi.scanDelete();
  WiFi.scanNetworks(true, false);         // true = asinkron, loop() tetap jalan dan LED tetap berkedip
  wsState = WS_SCAN;
  wsMulai = millis();
  Serial.println("[WiFi] memindai jaringan ...");
}

void mulaiCoba(uint32_t now) {
  Net& t = g_nets[kandidat[idxKandidat]];
  if (kRssi[idxKandidat] == -1000) Serial.printf("[WiFi] mencoba \"%s\" langsung ...\n", t.ssid);
  else Serial.printf("[WiFi] mencoba \"%s\" (sinyal %d dBm) ...\n", t.ssid, (int)kRssi[idxKandidat]);
  g_wifiAlasan = 0;
  WiFi.begin(t.ssid, t.pass);
  wsState = WS_COBA;
  wsMulai = now;
}

bool dalamDaftar(const String& s) {
  return indeksWifi(s) >= 0;
}

void cetakHasilScan(int n) {
  Serial.printf(">> %d jaringan terlihat:\n", n);
  for (int i = 0; i < n; i++) {
    String s = WiFi.SSID(i);
    if (s.length() == 0) continue;
    Serial.printf("   %-24s kanal %-2d  %4d dBm  %s\n", s.c_str(), (int)WiFi.channel(i),
                  (int)WiFi.RSSI(i), dalamDaftar(s) ? "<- tersimpan" : "");
  }
}

void wifiTugas(uint32_t now) {
  bool terhubung = (WiFi.status() == WL_CONNECTED);

  if (wsState == WS_SCANINFO) {           // scan manual dari perintah "wifi scan"
    int n = WiFi.scanComplete();
    if (n == WIFI_SCAN_RUNNING && now - wsMulai < 15000) return;
    if (n >= 0) cetakHasilScan(n); else Serial.println(">> scan gagal, coba lagi");
    WiFi.scanDelete();
    if (terhubung) wsState = WS_TERHUBUNG; else mulaiSiklusWifi();
    return;
  }

  if (terhubung) {
    if (wsState != WS_TERHUBUNG) {
      wsState = WS_TERHUBUNG;
      sejakTanpaBroker = now;
      configTime(7 * 3600, 0, "pool.ntp.org", "time.google.com");
      Serial.printf("[WiFi] TERSAMBUNG ke \"%s\"  ip=%s  rssi=%d\n", WiFi.SSID().c_str(),
                    WiFi.localIP().toString().c_str(), (int)WiFi.RSSI());
    }
    return;
  }
  if (wsState == WS_TERHUBUNG) {          // baru saja putus
    Serial.println("[WiFi] koneksi putus, mencari ulang");
    mulaiSiklusWifi();
    return;
  }

  switch (wsState) {
    case WS_SCAN: {
      int n = WiFi.scanComplete();
      if (n == WIFI_SCAN_RUNNING) {
        if (now - wsMulai > 15000) { WiFi.scanDelete(); wsState = WS_JEDA; wsMulai = now; }
        return;
      }
      if (n < 0) { wsState = WS_JEDA; wsMulai = now; return; }

      const int pilih = indeksWifi(wifiTujuan.length() ? wifiTujuan : wifiPilihan);
      jmlKandidat = 0;
      for (uint8_t k = 0; k < g_netCount; k++) {
        int32_t best = -1000;
        bool ada = false;
        for (int i = 0; i < n; i++) {
          if (WiFi.SSID(i) == g_nets[k].ssid) {
            ada = true;
            if (WiFi.RSSI(i) > best) best = WiFi.RSSI(i);
          }
        }
        // Hotspot bisa belum muncul pada pemindaian pertama setelah listrik menyala.
        if (ada || k == pilih) {
          kandidat[jmlKandidat] = k; kRssi[jmlKandidat] = best; jmlKandidat++;
        }
      }
      WiFi.scanDelete();
      // Pilihan tersimpan di depan, jaringan lain diurutkan menurut RSSI.
      for (uint8_t a = 1; a < jmlKandidat; a++) {
        int8_t kk = kandidat[a]; int32_t rr = kRssi[a]; int b = a - 1;
        while (b >= 0 && kandidat[b] != pilih && (kk == pilih || kRssi[b] < rr)) {
          kandidat[b + 1] = kandidat[b]; kRssi[b + 1] = kRssi[b]; b--;
        }
        kandidat[b + 1] = kk; kRssi[b + 1] = rr;
      }
      Serial.printf("[WiFi] %d jaringan terlihat, %d kandidat\n", n, jmlKandidat);
      idxKandidat = 0;
      while (idxKandidat < jmlKandidat && (jaringanGagal & (1U << kandidat[idxKandidat])))
        ++idxKandidat;
      if (idxKandidat == jmlKandidat) { jaringanGagal = 0; idxKandidat = 0; }
      if (jmlKandidat == 0) { wsState = WS_JEDA; wsMulai = now; }
      else mulaiCoba(now);
      break;
    }
    case WS_COBA:
      if (now - wsMulai > WIFI_COBA_MS) {
        Serial.printf("[WiFi] gagal tersambung ke \"%s\" (alasan terakhir = %d)\n",
                      g_nets[kandidat[idxKandidat]].ssid, (int)g_wifiAlasan);
        WiFi.disconnect(false, false);
        if (wifiTujuan.length()) {
          wifiTujuan = "";
          mulaiSiklusWifi();
          break;
        }
        idxKandidat++;
        if (idxKandidat < jmlKandidat) mulaiCoba(now);
        else { wsState = WS_JEDA; wsMulai = now; }
      }
      break;
    case WS_JEDA:
      if (now - wsMulai >= WIFI_JEDA_MS) mulaiSiklusWifi();
      break;
  }
}

// LED biru bawaan: kedap-kedip cepat = scan/menyambung, nyala terus = tersambung, mati = menunggu scan ulang
void updateLed(uint32_t now) {
  bool nyala;
  switch (wsState) {
    case WS_TERHUBUNG: nyala = true; break;
    case WS_JEDA:      nyala = false; break;
    default:           nyala = ((now / 200) & 1); break;
  }
  digitalWrite(PIN_LED_BIRU, nyala ? HIGH : LOW);
}

void onWifiPutus(WiFiEvent_t event, WiFiEventInfo_t info) {
  g_wifiAlasan = info.wifi_sta_disconnected.reason;
  static uint32_t terakhir = 0;
  uint32_t now = millis();
  if (now - terakhir < 5000) return;      // batasi cetakan supaya log tidak penuh
  terakhir = now;
  Serial.printf("[WiFi] putus/ditolak, alasan = %d (15/202 = sandi salah, 201 = nama tidak ketemu, 2 = MAC bermasalah)\n",
                (int)info.wifi_sta_disconnected.reason);
}

// perintah:  wifi add <nama> <sandi> | del <nama> | list | scan | status | connect | clear
void perintahWifi(const char* arg) {
  if (strncmp(arg, " use\t", 5) == 0) {
    const char* sep = strchr(arg + 5, '\t');
    IPAddress ip;
    if (!sep || !ip.fromString(String(arg + 5, sep - (arg + 5))) || !(uint32_t)ip) return;
    int idx = indeksWifi(sep + 1);
    if (idx < 0) { Serial.println(">> wifi belum tersimpan"); return; }
    ingatBroker(idx, ip);
    jaringanGagal = 0;
    wifiTujuan = "";
    ingatWifi(sep + 1);
    Serial.println(">> wifi pilihan diterima");
    mulaiSiklusWifi();
    return;
  }
  char cmd[12] = {0}, ss[40] = {0}, pw[72] = {0};
  int n;
  // Provisioning via USB: pemisah tab mempertahankan spasi dalam SSID dan sandi.
  if (strncmp(arg, " add\t", 5) == 0) {
    const char* name = arg + 5;
    const char* sep = strchr(name, '\t');
    if (!sep || sep == name || sep - name > 32 || strlen(sep + 1) > 64) return;
    memcpy(ss, name, sep - name);
    strlcpy(pw, sep + 1, sizeof(pw));
    strcpy(cmd, "add");
    n = 3;
  } else {
    n = sscanf(arg, "%11s %39s %71s", cmd, ss, pw);
    buangKutip(ss);
    buangKutip(pw);
  }

  if (n >= 2 && strcmp(cmd, "add") == 0) {
    if (strlen(ss) > 32 || strlen(pw) > 64) { Serial.println(">> nama maks 32 dan sandi maks 64 karakter"); return; }
    int idx = -1;
    for (uint8_t i = 0; i < g_netCount; i++) if (strcmp(g_nets[i].ssid, ss) == 0) idx = i;
    if (idx < 0) {
      if (g_netCount >= MAX_NETS) { Serial.println(">> daftar penuh, hapus dulu dengan: wifi del <nama>"); return; }
      idx = g_netCount++;
      g_nets[idx].brokerIp = 0;
    }
    strlcpy(g_nets[idx].ssid, ss, sizeof(g_nets[0].ssid));
    strlcpy(g_nets[idx].pass, (n >= 3) ? pw : "", sizeof(g_nets[0].pass));
    jaringanSimpan();
    Serial.printf(">> tersimpan: \"%s\" (%d jaringan di daftar)\n", ss, g_netCount);
    if (WiFi.status() != WL_CONNECTED) mulaiSiklusWifi();
  } else if (n >= 2 && strcmp(cmd, "del") == 0) {
    int idx = -1;
    for (uint8_t i = 0; i < g_netCount; i++) if (strcmp(g_nets[i].ssid, ss) == 0) idx = i;
    if (idx < 0) { Serial.printf(">> \"%s\" tidak ada di daftar (cek dengan: wifi list)\n", ss); return; }
    if (wifiPilihan == ss) ingatWifi("");
    jaringanGagal = 0;
    for (uint8_t i = idx; i + 1 < g_netCount; i++) g_nets[i] = g_nets[i + 1];
    g_netCount--;
    for (uint8_t i = 0; i < MAX_NETS; i++) {            // bersihkan sisa kunci lama
      char k[8];
      snprintf(k, sizeof(k), "ns%d", i);  prefs.remove(k);
      snprintf(k, sizeof(k), "np%d", i);  prefs.remove(k);
      snprintf(k, sizeof(k), "ni%d", i);  prefs.remove(k);
    }
    prefs.remove("ssid");                               // pastikan jaringan lama tidak muncul lagi
    prefs.remove("wpass");
    jaringanSimpan();
    Serial.printf(">> \"%s\" dihapus\n", ss);
    if (WiFi.status() == WL_CONNECTED && WiFi.SSID() == ss) mulaiSiklusWifi();
  } else if (strcmp(cmd, "list") == 0) {
    jaringanCetak();
  } else if (strcmp(cmd, "scan") == 0) {
    Serial.println(">> memindai ...");
    WiFi.scanDelete();
    WiFi.scanNetworks(true, false);
    wsState = WS_SCANINFO;
    wsMulai = millis();
  } else if (strcmp(cmd, "status") == 0) {
    String aktif = WiFi.SSID();
    Serial.printf(">> wifi status=%d ssid=\"%s\" ip=%s rssi=%d mac=%s prioritas=%d\n", (int)WiFi.status(),
                  aktif.c_str(), WiFi.localIP().toString().c_str(), (int)WiFi.RSSI(),
                  WiFi.macAddress().c_str(), aktif.length() && prefs.getString("wifiPref", "") == aktif);
  } else if (strcmp(cmd, "connect") == 0) {
    mulaiSiklusWifi();
  } else if (strcmp(cmd, "clear") == 0) {
    ingatWifi("");
    jaringanGagal = 0;
    g_netCount = 0;
    for (uint8_t i = 0; i < MAX_NETS; i++) {
      char k[8];
      snprintf(k, sizeof(k), "ns%d", i);  prefs.remove(k);
      snprintf(k, sizeof(k), "np%d", i);  prefs.remove(k);
      snprintf(k, sizeof(k), "ni%d", i);  prefs.remove(k);
    }
    prefs.remove("ssid");
    prefs.remove("wpass");
    jaringanSimpan();
    Serial.println(">> semua jaringan dihapus");
  } else {
    Serial.println(">> pakai: wifi add <nama> <sandi> | wifi del <nama> | wifi list | wifi scan | wifi status | wifi connect | wifi clear");
  }
}

// ===================== PERINTAH SERIAL (untuk uji tanpa Wi-Fi/MQTT) =====================
// Ketik di Serial Monitor (115200 baud, pilih "Newline") lalu Enter. Nilai uji TIDAK disimpan
// ke memori; restart ESP32 mengembalikan pengaturan tersimpan.
void jalankanPerintah(char* s) {
  float a = 0;
  int i = 0, v = 0;
  if (sscanf(s, "daya %f", &a) == 1) {
    g_simP = a;
    Serial.printf(">> daya simulasi = %.0f W (aktif hanya jika SIMULASI_DAYA = 1)\n", a);
  } else if (sscanf(s, "batas %f", &a) == 1) {
    g_batasDaya = constrain(a, 50.0f, 2000.0f);
    g_konfigBaru = true;
    Serial.printf(">> batas daya = %.0f W\n", (float)g_batasDaya);
  } else if (sscanf(s, "trip %f", &a) == 1) {
    g_suhuTrip = constrain(a, 25.0f, 80.0f);            // di mode uji boleh serendah 25 C
    g_konfigBaru = true;
    Serial.printf(">> batas suhu = %.1f C\n", (float)g_suhuTrip);
  } else if (sscanf(s, "saklar %d %d", &i, &v) == 2 && i >= 1 && i <= 4) {
    g_userOn[i - 1] = (v != 0);
    g_resetShed[i - 1] = true;
    g_konfigBaru = true;
    Serial.printf(">> saklar colokan %d = %s\n", i, v ? "ON" : "OFF");
  } else if (sscanf(s, "prio %d %d", &i, &v) == 2 && i >= 1 && i <= 4) {
    g_prio[i - 1] = (uint8_t)constrain(v, 1, 9);
    g_konfigBaru = true;
    Serial.printf(">> prioritas colokan %d = %d\n", i, (int)g_prio[i - 1]);
  } else if (sscanf(s, "mute %d", &v) == 1) {
    g_mute = (v != 0);
    g_konfigBaru = true;
    Serial.printf(">> buzzer dibisukan = %s\n", v ? "YA" : "TIDAK");
  } else if (strncmp(s, "mqtt", 4) == 0) {
    Serial.printf(">> mqtt %s  broker=%s:%u  awalan=%s  state=%d\n",
                  mqtt.connected() ? "TERSAMBUNG" : "putus", MQTT_HOST, (unsigned)MQTT_PORT, tAwalan, mqtt.state());
  } else if (strncmp(s, "wifi", 4) == 0) {
    perintahWifi(s + 4);
  } else {
    Serial.println(">> perintah: daya <W> | batas <W> | trip <C> | saklar <1-4> <0/1> | prio <1-4> <1-9> | mute <0/1> | mqtt | wifi add/del/list/scan/status/connect/clear");
  }
}

void prosesPerintahSerial() {
  static char buf[128];
  static uint8_t n = 0;
  while (Serial.available()) {
    char c = Serial.read();
    if (c == '\n' || c == '\r') {
      if (n > 0) { buf[n] = 0; jalankanPerintah(buf); n = 0; }
    } else if (n < sizeof(buf) - 1) {
      buf[n++] = c;
    }
  }
}

// ===================== SETUP & LOOP =====================
void setup() {
  // relay OFF paling awal, sebelum apa pun
  for (int i = 0; i < 4; i++) {
    pinMode(PIN_RELAY[i], OUTPUT);
    setRelay(i, false);
  }
  pinMode(PIN_BUZZER, OUTPUT);
  digitalWrite(PIN_BUZZER, LOW);
  pinMode(PIN_LED_BIRU, OUTPUT);
  digitalWrite(PIN_LED_BIRU, LOW);

  Serial.begin(115200);
  muatPengaturan();
  siapkanTopik();

  sensorSuhu.begin();
  sensorSuhu.setResolution(10);
  sensorSuhu.setWaitForConversion(false);
  sensorSuhu.requestTemperatures();
  Serial.printf("[Suhu] sensor terdeteksi: %d (seharusnya 4)\n", (int)sensorSuhu.getDeviceCount());

  antrianEvent = xQueueCreate(8, sizeof(EventMsg));
  energiInit();

  // task proteksi di core 0, terpisah dari loop() yang mengurus Wi-Fi dan MQTT
  xTaskCreatePinnedToCore(taskProteksi, "proteksi", 8192, NULL, 2, NULL, 0);

  WiFi.onEvent(onWifiPutus, ARDUINO_EVENT_WIFI_STA_DISCONNECTED);
  naikkanWifiDenganMac();
  jaringanCetak();
  mulaiSiklusWifi();

#if MQTT_TLS
  netClient.setCACert(MQTT_CA);
  netClient.setConnectionTimeout(2500);
  netClient.setHandshakeTimeout(5);
#endif
  mqtt.setServer(MQTT_HOST, MQTT_PORT);
  mqtt.setCallback(onMqttPesan);
  mqtt.setBufferSize(1024);
  mqtt.setKeepAlive(30);
  mqtt.setSocketTimeout(4);
}

void loop() {
  static uint32_t tKirim = 0, tSimpan = 0;
  uint32_t now = millis();

  wifiTugas(now);
  updateLed(now);
  mqttTugas(now);

  // kirim event notifikasi (buang kalau sedang offline)
  EventMsg e;
  while (xQueueReceive(antrianEvent, &e, 0) == pdTRUE) {
    if (mqtt.connected()) {
      String j = String("{\"kode\":\"") + e.kode + "\",\"teks\":\"" + e.teks + "\"}";
      mqtt.publish(tEvent, j.c_str(), false);
    }
  }

  if (mqtt.connected()) {
    if (g_konfigBaru) kirimKonfig();
    if (now - tKirim >= 2000) {          // data ke aplikasi tiap 2 detik
      tKirim = now;
      kirimTelemetri();
    }
  }

  // simpan pengaturan ke memori kalau ada perubahan
  if (g_dirty && now - tSimpan > 3000) {
    tSimpan = now;
    g_dirty = false;
    simpanPengaturan();
  }

  prosesPerintahSerial();

  delay(10);
}
