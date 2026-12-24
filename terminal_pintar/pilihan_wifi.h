#pragma once
#include <stdint.h>
#include <string.h>

// Satu bilangan desimal: sesi daftar saat ini diikuti nomor slot 1..8.
// Sesi berubah setiap koneksi MQTT dan setiap perubahan daftar.
inline int slotWifi(const uint8_t* data, unsigned int len, uint32_t sesi, int jumlah) {
  if (!sesi || len < 2 || len > 10 || data[0] == '0') return -1;
  uint32_t asal = 0;
  for (unsigned int i = 0; i + 1 < len; ++i) {
    if (data[i] < '0' || data[i] > '9') return -1;
    asal = asal * 10 + data[i] - '0';
  }
  const int slot = data[len - 1] - '1';
  return asal == sesi && slot >= 0 && slot < jumlah && slot < 8 ? slot : -1;
}

// provision/wifi: sesi uint32 big-endian, panjang SSID dan sandi, lalu byte keduanya.
// Hanya menambah slot baru. Jumlah slot ditulis terakhir agar entri parsial diabaikan.
template <typename Store, typename Network, size_t Capacity>
bool tambahWifi(Store& store, Network (&nets)[Capacity], uint8_t& count,
                uint32_t session, const uint8_t* data, size_t len) {
  if (!session || count >= Capacity || count >= 8 || len < 6) return false;
  uint32_t received = 0;
  for (int i = 0; i < 4; ++i) received = (received << 8) | data[i];
  const size_t n = data[4], p = data[5];
  if (received != session || !n || n > 32 || p < 8 || p > 63 || len != 6 + n + p) return false;
  const uint8_t* name = data + 6;
  const uint8_t* pass = name + n;
  bool nonSpace = false;
  for (size_t i = 0; i < n; ++i) {
    if (name[i] < 32 || name[i] == 127) return false;
    if (name[i] != ' ') nonSpace = true;
  }
  if (!nonSpace) return false;
  for (size_t i = 0; i < p; ++i) if (pass[i] < 32 || pass[i] > 126) return false;
  for (uint8_t i = 0; i < count; ++i)
    if (strlen(nets[i].ssid) == n && !memcmp(nets[i].ssid, name, n)) return false;

  // Daftar bawaan lama bisa berasal dari ssid/wpass atau header, belum dari ns0.
  uint8_t stored = store.getUChar("nc", 0);
  if (stored != count) {
    if (stored || count != 1 || !store.putString("ns0", nets[0].ssid)) return false;
    if (nets[0].pass[0] && !store.putString("np0", nets[0].pass)) return false;
    if (!nets[0].pass[0]) store.remove("np0");
    if (!store.putUInt("ni0", nets[0].brokerIp)) return false;
  }
  Network& next = nets[count];
  next = {};
  memcpy(next.ssid, name, n);
  memcpy(next.pass, pass, p);
  char key[] = "ns0";
  key[2] += count;
  bool ok = store.putString(key, next.ssid) == n;
  key[1] = 'i';
  ok = ok && store.putUInt(key, 0);
  key[1] = 'p';
  ok = ok && store.putString(key, next.pass) == p && store.putUChar("nc", count + 1);
  if (!ok) {
    store.remove(key);
    next = {};
    return false;
  }
  ++count;
  return true;
}
