#pragma once
#include <stdint.h>

enum class AksiColokan { Putus, Nyala };

// Pemanggil menyaring colokan yang boleh dipilih sesuai kondisi proteksi.
inline int pilihColokan(const volatile uint8_t prio[4], const volatile bool kandidat[4],
                        AksiColokan aksi) {
  int pilihan = -1;
  for (int i = 0; i < 4; i++) {
    if (!kandidat[i]) continue;
    // Jika seri, putus nomor terbesar dan nyalakan nomor terkecil dulu.
    if (pilihan < 0 || (aksi == AksiColokan::Putus
                            ? prio[i] >= prio[pilihan]
                            : prio[i] < prio[pilihan])) {
      pilihan = i;
    }
  }
  return pilihan;
}
