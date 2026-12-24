#include <assert.h>
#include <string.h>
#include <map>
#include <string>
#include "../terminal_pintar/pilihan_wifi.h"

struct Network { char ssid[33]; char pass[65]; uint32_t brokerIp; };
struct Store {
  std::map<std::string, std::string> fields;
  uint8_t count = 1;
  bool fail = false;
  uint8_t getUChar(const char*, uint8_t) { return count; }
  size_t putUChar(const char*, uint8_t n) {
    if (fail) return 0;
    count = n;
    return 1;
  }
  size_t putString(const char* k, const char* v) {
    fields[k] = v;
    return strlen(v);
  }
  size_t putUInt(const char*, uint32_t) { return 4; }
  void remove(const char* key) { fields.erase(key); }
};

int main() {
  auto read = [](const char* s) {
    return slotWifi(reinterpret_cast<const uint8_t*>(s), strlen(s), 123, 4);
  };
  assert(read("1231") == 0);
  assert(read("1234") == 3);
  assert(read("1242") == -1);
  assert(read("1230") == -1);
  assert(read("1235") == -1);
  assert(read("01231") == -1);
  assert(read("1231x") == -1);
  assert(read("1231\n") == -1);
  assert(read("") == -1);
  assert(read("1231.0") == -1);
  assert(slotWifi(reinterpret_cast<const uint8_t*>("2000000008"), 10, 200000000, 8) == 7);
  assert(slotWifi(reinterpret_cast<const uint8_t*>("01"), 2, 0, 8) == -1);
  Network nets[8] = {{"Lab A", "test-only", 100}};
  Store store;
  uint8_t count = 1;
  auto add = [&](uint32_t session, std::string name, std::string pass) {
    std::string data("\0\0\0\x7b", 4);
    data += char(name.size());
    data += char(pass.size());
    data += name + pass;
    return tambahWifi(store, nets, count, session,
                      reinterpret_cast<const uint8_t*>(data.data()), data.size());
  };
  const std::string pass = "  abc def  ";
  assert(!add(124, "Lab B", pass));
  assert(!add(123, "Lab A", pass));
  assert(!add(123, "Lab\nB", pass));
  assert(!add(123, std::string(33, 'b'), pass));
  assert(!add(123, "Lab B", "short"));
  assert(!add(123, "Lab B", std::string(64, 'b')));
  assert(!add(123, "Lab B", std::string(12, '\0')));
  assert(store.fields.empty());
  store.fail = true;
  assert(!add(123, "Lab B", pass));
  assert(count == 1 && store.count == 1 && !nets[1].pass[0] && !store.fields.count("np1"));
  store.fail = false;
  assert(add(123, "Ruang é", pass));
  assert(count == 2 && store.count == 2 && store.fields["ns1"] == "Ruang é");
  assert(store.fields["np1"] == pass && pass == nets[1].pass);
  assert(nets[0].brokerIp == 100 && nets[1].brokerIp == 0);
  count = store.count = 7;
  assert(add(123, std::string(32, 'x'), std::string(63, 'p')));
  assert(!add(123, "Lab C", pass));
}
