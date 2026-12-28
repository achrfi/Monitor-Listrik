#include <assert.h>
#include "../terminal_pintar/prioritas.h"

static void cekUrutan(const uint8_t prio[4], const int urutanPutus[4]) {
  bool aktif[4] = {true, true, true, true};
  bool menunggu[4] = {true, true, true, true};
  for (int i = 0; i < 4; i++) {
    const int putus = pilihColokan(prio, aktif, AksiColokan::Putus);
    const int nyala = pilihColokan(prio, menunggu, AksiColokan::Nyala);
    assert(putus + 1 == urutanPutus[i]);
    assert(nyala + 1 == urutanPutus[3 - i]);
    aktif[putus] = false;
    menunggu[nyala] = false;
  }
  assert(pilihColokan(prio, aktif, AksiColokan::Putus) == -1);
  assert(pilihColokan(prio, menunggu, AksiColokan::Nyala) == -1);
}

int main() {
  const uint8_t awal[] = {1, 2, 3, 4};
  const int urutanAwal[] = {4, 3, 2, 1};
  cekUrutan(awal, urutanAwal);
  const uint8_t terbalik[] = {4, 3, 2, 1};
  const int urutanTerbalik[] = {1, 2, 3, 4};
  cekUrutan(terbalik, urutanTerbalik);
  const uint8_t campur[] = {2, 9, 1, 9};
  const int urutanCampur[] = {4, 2, 1, 3};
  cekUrutan(campur, urutanCampur);
  const uint8_t seri[] = {4, 4, 4, 4};
  const int urutanSeri[] = {4, 3, 2, 1};
  cekUrutan(seri, urutanSeri);
  const bool tersedia[] = {true, true, false, false};
  assert(pilihColokan(campur, tersedia, AksiColokan::Putus) == 1);
  assert(pilihColokan(campur, tersedia, AksiColokan::Nyala) == 0);
}
