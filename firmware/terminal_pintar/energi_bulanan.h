// energi_bulanan.h  -- hitung kWh bulan ini & hari ini di ESP32 (tahan mati listrik)
// Cara pakai:
//   1) #include "energi_bulanan.h" di terminal_pintar.ino (satu folder)
//   2) di setup(): energiInit();  (boleh dipanggil sebelum Wi-Fi tersambung)
//   3) di task PZEM, setelah bacaan VALID: energiUpdate(En);   // En = pzem.energy() (kWh)
//   4) kirim ke aplikasi: g_kwhBulan, g_kwhHari, g_hariKe, g_hariDlmBulan
// Prinsip: PZEM menyimpan kWh kumulatif sendiri (tidak hilang saat mati listrik).
// ESP hanya menyimpan "patokan" kWh di awal bulan/hari. Pemakaian = kWh sekarang - patokan.
#pragma once
#include <Arduino.h>
#include <Preferences.h>
#include <time.h>

volatile float g_kwhBulan = NAN;   // kWh sejak tanggal 1 bulan ini
volatile float g_kwhHari  = NAN;   // kWh sejak 00:00 hari ini
volatile int   g_hariKe = 0;       // tanggal hari ini (1..31)
volatile int   g_hariDlmBulan = 30;

static Preferences peE;
static float baseBulan = NAN, baseHari = NAN;
static int   simBulan = -1, simHari = -1;   // bulan/hari saat patokan terakhir disimpan

static int hariDlmBulan(int tahun, int bulan0) {          // bulan0: 0..11
  static const uint8_t h[12] = {31,28,31,30,31,30,31,31,30,31,30,31};
  if (bulan0 == 1 && ((tahun % 4 == 0 && tahun % 100 != 0) || tahun % 400 == 0)) return 29;
  return h[bulan0];
}

void energiInit() {
  configTime(7 * 3600, 0, "pool.ntp.org", "time.google.com");   // WIB (UTC+7)
  peE.begin("energi", false);
  baseBulan = peE.getFloat("bb", NAN);
  baseHari  = peE.getFloat("bh", NAN);
  simBulan  = peE.getInt("mb", -1);
  simHari   = peE.getInt("md", -1);
}

// panggil setiap ada bacaan PZEM valid (eTotal = kWh kumulatif dari PZEM)
void energiUpdate(float eTotal) {
  if (isnan(eTotal)) return;
  struct tm t;
  if (!getLocalTime(&t, 0)) return;          // jam belum sinkron (NTP) -> tunda, jangan hitung
  if (t.tm_year < 120) return;               // tahun < 2020 = jam belum valid

  bool simpan = false;
  // PZEM pernah di-reset (kWh turun)? mulai hitung dari 0
  if (!isnan(baseBulan) && eTotal < baseBulan) { baseBulan = 0; simpan = true; }
  if (!isnan(baseHari)  && eTotal < baseHari)  { baseHari  = 0; simpan = true; }

  if (isnan(baseBulan) || simBulan != t.tm_mon) { baseBulan = eTotal; simBulan = t.tm_mon; simpan = true; }
  if (isnan(baseHari)  || simHari  != t.tm_mday) { baseHari  = eTotal; simHari  = t.tm_mday; simpan = true; }

  if (simpan) {                              // hanya saat ganti hari/bulan -> flash awet
    peE.putFloat("bb", baseBulan); peE.putFloat("bh", baseHari);
    peE.putInt("mb", simBulan);    peE.putInt("md", simHari);
  }
  g_kwhBulan = eTotal - baseBulan;
  g_kwhHari  = eTotal - baseHari;
  g_hariKe   = t.tm_mday;
  g_hariDlmBulan = hariDlmBulan(t.tm_year + 1900, t.tm_mon);
}
