#pragma once
#include <stdint.h>

// Salin sebagai mqtt_local.h. Gunakan ID yang sama dengan server/data/mqtt.json.
const char* DEVICE_ID = "ISI_ID_UNIK";

// Biarkan placeholder jika mengatur Wi-Fi melalui USB.
const char* WIFI_SSID = "ISI_NAMA_WIFI";
const char* WIFI_PASS = "ISI_PASSWORD_WIFI";

// MAC lokal untuk board dengan MAC bawaan kosong. Pilih nilai unik per perangkat.
static const uint8_t BOARD_MAC[6] = {0x02, 0x00, 0x00, 0x00, 0x00, 0x01};

// Gunakan nama mDNS yang tercantum dalam SAN sertifikat broker dan akun khusus ESP32.
static const char MQTT_HOST[] = "nama-laptop.local";
static const unsigned short MQTT_PORT = 18883;
static const char MQTT_USER[] = "ISI_USER_ESP32";
static const char MQTT_PASS[] = "ISI_SANDI_ESP32";
static const char MQTT_CA[] = R"CERT(-----BEGIN CERTIFICATE-----
ISI_SERTIFIKAT_CA_PUBLIK
-----END CERTIFICATE-----
)CERT";
