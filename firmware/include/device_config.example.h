#pragma once

constexpr char WIFI_SSID[] = "NAMA_WIFI";
constexpr char WIFI_PASSWORD[] = "PASSWORD_WIFI";
constexpr char SERVER_URL[] = "http://192.168.1.10:8080";
constexpr char DEVICE_TOKEN[] = "ISI_IOT_DEVICE_TOKEN";

// Set to true after checking the input polarity in a low voltage bench test.
constexpr bool RELAY_ACTIVE_LOW = true;

// The hardware build keeps a group locked until its verified sensor ROM is set.
// Run the serial command SCAN and identify the probes individually.
constexpr uint8_t SENSOR_ROMS[2][8] = {
    {0, 0, 0, 0, 0, 0, 0, 0}, // Group 1. Outlets 1 and 2.
    {0, 0, 0, 0, 0, 0, 0, 0}, // Group 2. Outlets 3 and 4.
};
