// Uji lokal tanpa board: g++ -std=c++11 firmware/tests/test_pzem.cpp -o /tmp/test_pzem
#include <assert.h>
#include "../terminal_pintar/validasi_pzem.h"

int main() {
  assert(dayaPzemValid(236, 0, 0));
  assert(dayaPzemValid(236, 0, 1.6f));   // arus di bawah resolusi
  assert(dayaPzemValid(235, 0.047f, 5.5f));
  assert(dayaPzemValid(230, 4, 910));    // overload sah: tetap ditangani ESP32
  assert(dayaPzemValid(230, 8, 1600));
  assert(dayaPzemValid(230, 100, 23000));
  assert(!dayaPzemValid(236, 0, 142895184));
  assert(!dayaPzemValid(236, 100, 142895184));
  assert(!dayaPzemValid(236, 0, 1500));
  assert(!dayaPzemValid(14.5f, 0, 0));
  assert(!dayaPzemValid(235, -1, 0));
  assert(!dayaPzemValid(235, 0, -1));
  assert(!dayaPzemValid(NAN, 0, 0));
  assert(!dayaPzemValid(235, INFINITY, 0));
  assert(!dayaPzemValid(235, 0, NAN));
  assert(dataPzemValid(0.032f, 50, 0));
  assert(dataPzemValid(0, 49.9f, 1));
  assert(!dataPzemValid(0, 0, 1));
  assert(!dataPzemValid(0, 50, 1.1f));
  assert(!dataPzemValid(NAN, 50, 0));
}
