#pragma once
#include <math.h>

// Rentang terluas PZEM-004T v3 (termasuk varian 100 A). Ini batas validitas
// sensor, bukan batas daya terminal. Proteksi tetap menggunakan g_batasDaya.
inline bool dayaPzemValid(float volt, float ampere, float watt) {
  if (!isfinite(volt) || volt < 80 || volt > 260 ||
      !isfinite(ampere) || ampere < 0 || ampere > 100 ||
      !isfinite(watt) || watt < 0 || watt > 23000) return false;

  // Daya aktif tidak melebihi daya semu. Beri toleransi pembacaan 3% dan
  // 6 W untuk arus kecil yang ditampilkan nol (0,02 A pada 260 V = 5,2 VA).
  return watt <= volt * ampere * 1.03f + 6.0f;
}

inline bool dataPzemValid(float kwh, float hz, float pf) {
  return isfinite(kwh) && kwh >= 0 && kwh <= 10000 &&
         isfinite(hz) && hz >= 45 && hz <= 65 &&
         isfinite(pf) && pf >= 0 && pf <= 1;
}
