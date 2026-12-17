#include <Arduino.h>
#include <ArduinoJson.h>
#include <DallasTemperature.h>
#include <HTTPClient.h>
#include <OneWire.h>
#include <PZEM004Tv30.h>
#include <Preferences.h>
#include <WiFi.h>
#include <driver/gpio.h>
#include <esp_mac.h>
#include <esp_random.h>
#include <esp_system.h>

#include <algorithm>
#include <cmath>
#include <cstring>
#include <deque>
#include <iterator>
#include <utility>

#include "controller.h"

#if __has_include("device_config.h")
#include "device_config.h"
constexpr bool hasDeviceConfig = true;
#else
#include "device_config.example.h"
constexpr bool hasDeviceConfig = false;
#endif

namespace {
constexpr bool simulated = SIMULASI_DAYA == 1;
#if defined(MONITOR_SERIAL_SYNC)
constexpr bool usbTransport = simulated && MONITOR_SERIAL_SYNC == 1;
#else
constexpr bool usbTransport = false;
#endif
constexpr uint8_t relayPins[] = {25, 26, 27, 33};
constexpr uint8_t buzzerPin = 23;
constexpr uint32_t samplePeriod = 1000;
constexpr uint32_t usbResponseTimeout = 3000;
constexpr size_t queueLimit = 48;

struct Measurements {
    float voltage = NAN, current = NAN, power = NAN, energy = NAN;
    float factor = NAN, frequency = NAN;
    std::array<float, 2> temperatures{{NAN, NAN}};
};

struct QueuedEvent { uint32_t id; monitor::Event event; };
struct Ack { uint32_t id; const char* reason; };

monitor::Controller controller;
Measurements measures;
OneWire oneWire(4);
DallasTemperature probes(&oneWire);
PZEM004Tv30* meter = nullptr;
Preferences preferences;
bool preferencesReady = false;
std::deque<QueuedEvent> events;
std::deque<Ack> acknowledgements;
uint32_t eventId = 0;
uint32_t sequence = 0;
uint32_t lastCommand = 0;
char bootId[17]{};

bool simMeterFailed = false;
float simEnergy = 0;
std::array<float, 2> simTemperatures{{28, 29}};

SemaphoreHandle_t mailbox = nullptr;
TaskHandle_t networkTaskHandle = nullptr;
String outgoing;
uint32_t outgoingSequence = 0;
String incoming;
uint32_t requestStartedAt = 0;
uint32_t usbSentAt = 0;
uint32_t usbSentSequence = 0;
bool usbAwaitingReply = false;

template<class T>
void enqueue(std::deque<T>& queue, const T& value) {
    if (queue.size() == queueLimit) queue.pop_front();
    queue.push_back(value);
}

template<class T>
void removeReceived(std::deque<T>& queue, JsonArrayConst ids) {
    for (uint32_t id : ids) {
        for (auto item = queue.begin(); item != queue.end(); ++item) {
            if (item->id == id) {
                queue.erase(item);
                break;
            }
        }
    }
}

void writeOutputs() {
    for (size_t i = 0; i < controller.outlets().size(); ++i) {
        digitalWrite(relayPins[i], controller.outlets()[i].relay != RELAY_ACTIVE_LOW ? HIGH : LOW);
    }
    digitalWrite(buzzerPin, controller.buzzer() ? HIGH : LOW);
}

bool decodeSettings(JsonVariantConst object, monitor::Settings& settings) {
    if (!object["revision"].is<uint32_t>() || !object["power_limit_w"].is<float>()
        || !object["temperature_limit_c"].is<float>() || !object["buzzer_muted"].is<bool>()) return false;
    const float watts = object["power_limit_w"];
    const float temp = object["temperature_limit_c"];
    const auto priorities = object["priorities"].as<JsonArrayConst>();
    if (watts < 50 || watts > 2000 || temp < 40 || temp > 80 || priorities.size() != 4) return false;
    for (size_t i = 0; i < priorities.size(); ++i) {
        if (!priorities[i].is<int>()) return false;
        const int value = priorities[i];
        if (value < 1 || value > 9) return false;
        settings.priority[i] = value;
    }
    const float overrideWatts = object["simulation_power_w"] | -1.0f;
    settings.simulationWatts = simulated && overrideWatts >= 0 && overrideWatts <= 25000
        ? overrideWatts : -1.0f;
    settings.revision = object["revision"];
    settings.powerLimit = watts;
    settings.tempLimit = temp;
    settings.muted = object["buzzer_muted"];
    return true;
}

void jsonNumber(JsonObject object, const char* key, float value) {
    if (std::isfinite(value)) object[key] = value;
    else object[key] = nullptr;
}

void publishSnapshot(uint32_t now) {
    for (const auto& event : controller.takeEvents()) enqueue(events, {++eventId, event});
    JsonDocument doc;
    doc["boot_id"] = bootId;
    doc["seq"] = ++sequence;
    doc["applied_revision"] = controller.settings().revision;
    doc["simulated"] = simulated;
    doc["pzem_healthy"] = controller.meterHealthy();
    doc["pzem_locked"] = controller.meterLocked();
    doc["pzem_reset_ready"] = controller.pzemResetReady();

    auto metrics = doc["metrics"].to<JsonObject>();
    jsonNumber(metrics, "voltage_v", measures.voltage);
    jsonNumber(metrics, "current_a", measures.current);
    jsonNumber(metrics, "power_w", measures.power);
    jsonNumber(metrics, "energy_kwh", measures.energy);
    jsonNumber(metrics, "power_factor", measures.factor);
    jsonNumber(metrics, "frequency_hz", measures.frequency);
    jsonNumber(metrics, "temperature_1_c", measures.temperatures[0]);
    jsonNumber(metrics, "temperature_2_c", measures.temperatures[1]);

    auto groups = doc["groups"].to<JsonArray>();
    for (size_t i = 0; i < controller.groups().size(); ++i) {
        const auto& group = controller.groups()[i];
        auto row = groups.add<JsonObject>();
        row["healthy"] = group.healthy;
        row["overheat"] = group.overheat;
        row["sensor_fault"] = group.sensorFault;
        row["reset_ready"] = controller.groupResetReady(i, now);
    }

    auto outlets = doc["outlets"].to<JsonArray>();
    for (size_t i = 0; i < controller.outlets().size(); ++i) {
        const auto& outlet = controller.outlets()[i];
        auto row = outlets.add<JsonObject>();
        row["requested_on"] = outlet.requested;
        row["relay_on"] = outlet.relay;
        row["reason"] = controller.reason(i);
    }

    auto eventRows = doc["events"].to<JsonArray>();
    for (const auto& item : events) {
        auto row = eventRows.add<JsonObject>();
        row["id"] = item.id;
        row["code"] = item.event.code;
        if (item.event.outlet) row["outlet"] = item.event.outlet;
        if (item.event.group) row["group"] = item.event.group;
    }
    auto ackRows = doc["acks"].to<JsonArray>();
    for (const auto& item : acknowledgements) {
        auto row = ackRows.add<JsonObject>();
        row["id"] = item.id;
        row["reason"] = item.reason;
        row["applied"] = strcmp(item.reason, "ok") == 0;
    }

    String body;
    serializeJson(doc, body);
    xSemaphoreTake(mailbox, portMAX_DELAY);
    outgoing = std::move(body);
    outgoingSequence = sequence;
    xSemaphoreGive(mailbox);
    if (networkTaskHandle != nullptr) xTaskNotifyGive(networkTaskHandle);
}

const char* runCommand(JsonObjectConst command, uint32_t now) {
    const char* kind = command["type"] | "";
    if (strcmp(kind, "set_outlet") == 0) {
        const int outlet = command["outlet"] | 0;
        if (outlet >= 1 && outlet <= 4 && command["on"].is<bool>()) {
            return controller.setOutlet(outlet - 1, command["on"], now);
        }
    }
    if (strcmp(kind, "reset_group") == 0) {
        const int group = command["group"] | 0;
        if (group >= 1 && group <= 2) return controller.resetGroup(group - 1, now);
    }
    if (strcmp(kind, "reset_pzem") == 0) return controller.resetPzem();
    return "expired";
}

bool consumeResponse() {
    String response;
    xSemaphoreTake(mailbox, portMAX_DELAY);
    response = std::move(incoming);
    incoming = "";
    const uint32_t sentAt = requestStartedAt;
    xSemaphoreGive(mailbox);
    if (response.isEmpty()) return false;

    JsonDocument doc;
    if (deserializeJson(doc, response)) return false;
    removeReceived(events, doc["received_event_ids"].as<JsonArrayConst>());
    removeReceived(acknowledgements, doc["received_ack_ids"].as<JsonArrayConst>());

    bool stateChanged = false;
    monitor::Settings next;
    if (decodeSettings(doc["settings"], next) && next.revision != controller.settings().revision) {
        controller.configure(next);
        stateChanged = true;
        if (preferencesReady) {
            String saved;
            serializeJson(doc["settings"], saved);
            preferences.putString("settings", saved);
        }
    }

    for (const auto command : doc["commands"].as<JsonArrayConst>()) {
        const uint32_t id = command["id"] | 0U;
        if (id <= lastCommand) continue;
        lastCommand = id;
        // Subtract the entire round trip so network delays cannot extend the deadline.
        const uint32_t ttl = command["ttl_ms"] | 0U;
        const uint32_t now = millis();
        const char* result = now - sentAt >= ttl
            ? "expired" : runCommand(command.as<JsonObjectConst>(), now);
        writeOutputs();
        enqueue(acknowledgements, {id, result});
        stateChanged = true;
    }
    return stateChanged;
}

void networkTask(void*) {
    const String url = String(SERVER_URL) + "/api/device/sync";
    const String auth = String("Bearer ") + DEVICE_TOKEN;
    uint32_t lastAttempted = 0;
    for (;;) {
        if (WiFi.status() == WL_CONNECTED) {
            String body;
            xSemaphoreTake(mailbox, portMAX_DELAY);
            if (incoming.isEmpty() && outgoingSequence != lastAttempted) {
                body = outgoing;
                lastAttempted = outgoingSequence;
            }
            xSemaphoreGive(mailbox);

            if (!body.isEmpty()) {
                WiFiClient client;
                HTTPClient http;
                http.setConnectTimeout(900);
                http.setTimeout(1200);
                const uint32_t started = millis();
                if (http.begin(client, url)) {
                    http.addHeader("Content-Type", "application/json");
                    http.addHeader("Authorization", auth);
                    const int status = http.POST(body);
                    if (status == HTTP_CODE_OK && http.getSize() > 0 && http.getSize() <= 8192) {
                        String result = http.getString();
                        xSemaphoreTake(mailbox, portMAX_DELAY);
                        incoming = std::move(result);
                        requestStartedAt = started;
                        xSemaphoreGive(mailbox);
                    } else {
                        Serial.printf("Sinkronisasi HTTP: %d\n", status);
                    }
                    http.end();
                }
            }
        }
        ulTaskNotifyTake(pdTRUE, pdMS_TO_TICKS(samplePeriod));
    }
}

void prepareDemoMac() {
    uint8_t mac[6]{};
    const auto allZero = [](uint8_t byte) { return byte == 0; };
    if (esp_efuse_mac_get_default(mac) == ESP_OK
        && (mac[0] & 1) == 0
        && !std::all_of(std::begin(mac), std::end(mac), allZero)) return;

    const bool saved = preferencesReady && preferences.getBytesLength("demo-mac") == sizeof(mac)
        && preferences.getBytes("demo-mac", mac, sizeof(mac)) == sizeof(mac)
        && (mac[0] & 3) == 2;
    if (!saved) {
        esp_fill_random(mac, sizeof(mac));
        mac[0] = (mac[0] & 0xfc) | 0x02;
    }
    if (esp_base_mac_addr_set(mac) != ESP_OK) {
        Serial.println("Wi-Fi: gagal menyiapkan alamat lokal mode demo.");
        return;
    }
    if (!saved && preferencesReady) preferences.putBytes("demo-mac", mac, sizeof(mac));
    Serial.println("Wi-Fi: alamat bawaan tidak valid; mode demo memakai alamat lokal.");
}

void logWifiEvent(WiFiEvent_t event, WiFiEventInfo_t info) {
    if (event == ARDUINO_EVENT_WIFI_STA_GOT_IP) {
        const IPAddress ip(info.got_ip.ip_info.ip.addr);
        Serial.printf("Wi-Fi terhubung. IP: %s\n", ip.toString().c_str());
    } else if (event == ARDUINO_EVENT_WIFI_STA_DISCONNECTED) {
        Serial.printf("Wi-Fi putus. Kode: %u\n",
                      static_cast<unsigned>(info.wifi_sta_disconnected.reason));
    }
}

void sampleHardware() {
    measures = Measurements{};
    const float voltage = meter->voltage();
    if (std::isfinite(voltage)) {
        measures.voltage = voltage;
        measures.current = meter->current();
        measures.power = meter->power();
        measures.energy = meter->energy();
        measures.factor = meter->pf();
        measures.frequency = meter->frequency();
    }
    for (size_t i = 0; i < measures.temperatures.size(); ++i) {
        const auto& rom = SENSOR_ROMS[i];
        if (rom[0] != 0x28 || OneWire::crc8(rom, 7) != rom[7]
            || memcmp(SENSOR_ROMS[0], SENSOR_ROMS[1], 8) == 0) continue;
        const float reading = probes.getTempC(rom);
        if (std::isfinite(reading) && reading >= -55 && reading <= 125) {
            measures.temperatures[i] = reading;
        }
    }
    probes.requestTemperatures();
}

void sampleSimulation(uint32_t elapsed) {
    measures = Measurements{};
    measures.temperatures = simTemperatures;
    if (simMeterFailed) return;

    float total = 0;
    for (const auto& outlet : controller.outlets()) if (outlet.relay) total += 120;
    const float overrideWatts = controller.settings().simulationWatts;
    measures.power = overrideWatts >= 0 ? overrideWatts : total;
    measures.voltage = 230;
    measures.current = measures.power / measures.voltage;
    measures.factor = measures.power > 0 ? 1 : 0;
    measures.frequency = 50;
    simEnergy += measures.power * elapsed / 3600000000.0f;
    measures.energy = simEnergy;
}

void handleSerial(String command) {
    command.trim();
    if (usbTransport && command.startsWith("IOT_REPLY ")) {
        const int separator = command.indexOf(' ', 10);
        if (separator > 10 && usbAwaitingReply
            && static_cast<uint32_t>(command.substring(10, separator).toInt()) == usbSentSequence) {
            incoming = command.substring(separator + 1);
            requestStartedAt = usbSentAt;
            usbAwaitingReply = false;
        }
        return;
    }
    command.toUpperCase();
    if (!simulated && command == "SCAN") {
        uint8_t address[8];
        oneWire.reset_search();
        while (oneWire.search(address)) {
            if (address[0] != 0x28 || OneWire::crc8(address, 7) != address[7]) continue;
            Serial.print("{");
            for (int i = 0; i < 8; ++i) Serial.printf("%s0x%02X", i ? ", " : "", address[i]);
            Serial.println("}");
        }
        probes.requestTemperatures();
    } else if (simulated && (command.startsWith("T1 ") || command.startsWith("T2 "))) {
        const size_t index = command[1] - '1';
        if (command.substring(3) == "FAIL") {
            simTemperatures[index] = NAN;
        } else {
            char* end = nullptr;
            const char* value = command.c_str() + 3;
            const float parsed = strtof(value, &end);
            if (value == end || *end != '\0' || !std::isfinite(parsed) || parsed < -55 || parsed > 125) {
                Serial.println("Isi suhu -55 sampai 125, atau FAIL.");
                return;
            }
            simTemperatures[index] = parsed;
        }
        Serial.printf("Suhu simulasi %u diperbarui.\n", static_cast<unsigned>(index + 1));
    } else if (simulated && (command == "PZEM FAIL" || command == "PZEM OK")) {
        simMeterFailed = command == "PZEM FAIL";
        Serial.println("Status PZEM simulasi diperbarui.");
    }
}

void readSerial() {
    static String buffer;
    static bool overflow = false;
    const size_t maxLine = usbTransport ? 8192 : 40;
    while (Serial.available()) {
        const char c = Serial.read();
        if (c == '\n' || c == '\r') {
            if (!overflow && !buffer.isEmpty()) handleSerial(buffer);
            buffer = "";
            overflow = false;
        } else if (buffer.length() < maxLine) {
            buffer += c;
        } else {
            overflow = true;
        }
    }
}
}

void setup() {
    for (const auto pin : relayPins) {
        const uint32_t off = RELAY_ACTIVE_LOW ? HIGH : LOW;
        gpio_set_level(static_cast<gpio_num_t>(pin), off);
        pinMode(pin, OUTPUT);
        digitalWrite(pin, off);
    }
    pinMode(buzzerPin, OUTPUT);
    digitalWrite(buzzerPin, LOW);
    Serial.begin(115200);
    Serial.println(simulated ? "Monitor Listrik | SIMULASI | LED atau beban DC rendah"
                            : "Monitor Listrik | pengukuran PZEM");
    snprintf(bootId, sizeof(bootId), "%08lx%08lx",
             static_cast<unsigned long>(esp_random()), static_cast<unsigned long>(esp_random()));

    preferencesReady = preferences.begin(simulated ? "monitor-demo" : "monitor-real", false);
    if (preferencesReady) {
        JsonDocument stored;
        const String saved = preferences.getString("settings", "{}");
        monitor::Settings settings;
        if (!deserializeJson(stored, saved) && decodeSettings(stored.as<JsonVariantConst>(), settings)) {
            controller.configure(settings);
        }
    }

    if (!simulated) {
        meter = new PZEM004Tv30(Serial2, 16, 17);
        probes.begin();
        probes.setWaitForConversion(false);
        probes.requestTemperatures();
    }
    mailbox = xSemaphoreCreateMutex();
    if (mailbox == nullptr) {
        Serial.println("Gagal menyiapkan sinkronisasi. Relay tetap OFF.");
        for (;;) delay(1000);
    }

    if (usbTransport) {
        Serial.println("Mode demo menggunakan sinkronisasi USB.");
    } else if (hasDeviceConfig) {
        if (simulated) prepareDemoMac();
        WiFi.onEvent(logWifiEvent);
        WiFi.mode(WIFI_STA);
        WiFi.setAutoReconnect(true);
        WiFi.begin(WIFI_SSID, WIFI_PASSWORD);
        if (xTaskCreatePinnedToCore(networkTask, "sync", 8192, nullptr, 1, &networkTaskHandle, 0) != pdPASS) {
            Serial.println("Tugas jaringan gagal dimulai.");
        }
    } else {
        Serial.println("Salin dan isi include/device_config.h untuk mengaktifkan Wi-Fi.");
    }
}

void loop() {
    static uint32_t lastSample = millis();
    const uint32_t now = millis();
    readSerial();
    if (now - lastSample >= samplePeriod) {
        const uint32_t elapsed = now - lastSample;
        lastSample = now;
        if (simulated) sampleSimulation(elapsed);
        else sampleHardware();
        controller.sample(millis(), measures.power, measures.temperatures);
        writeOutputs();
        publishSnapshot(millis());
    }
    if (consumeResponse()) {
        writeOutputs();
        if (sequence > 0) publishSnapshot(millis());
    }
    const uint32_t syncNow = millis();
    if (usbTransport && outgoingSequence != usbSentSequence
        && (!usbAwaitingReply || syncNow - usbSentAt >= usbResponseTimeout)) {
        usbSentAt = syncNow;
        usbSentSequence = outgoingSequence;
        usbAwaitingReply = true;
        Serial.print("IOT_SYNC ");
        Serial.println(outgoing);
    }
    delay(5);
}
