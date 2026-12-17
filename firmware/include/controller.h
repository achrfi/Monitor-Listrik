#pragma once

#include <array>
#include <cstddef>
#include <cstdint>
#include <vector>

namespace monitor {

struct Settings {
    uint32_t revision = 0;
    float powerLimit = 300;
    float tempLimit = 60;
    std::array<int, 4> priority{{4, 3, 2, 1}};
    bool muted = false;
    float simulationWatts = -1;
};

struct Event {
    const char* code;
    int outlet = 0;
    int group = 0;
};

struct Outlet {
    bool requested = false;
    bool relay = false;
    bool shed = false;
    bool coolingDown = false;
    uint32_t failedAt = 0;
};

struct Group {
    bool healthy = false;
    bool overheat = false;
    bool sensorFault = false;
    bool cool = false;
    uint8_t bad = 0;
    uint8_t good = 0;
    uint32_t coolSince = 0;
    float temperature = 0;
};

class Controller {
public:
    void configure(const Settings& next);
    void sample(uint32_t now, float watts, const std::array<float, 2>& temperatures);
    const char* setOutlet(size_t index, bool on, uint32_t now);
    const char* resetGroup(size_t group, uint32_t now);
    const char* resetPzem();
    bool groupResetReady(size_t group, uint32_t now) const;
    bool pzemResetReady() const;
    bool buzzer() const;
    const char* reason(size_t outlet) const;
    const Settings& settings() const { return config; }
    const std::array<Outlet, 4>& outlets() const { return loads; }
    const std::array<Group, 2>& groups() const { return thermal; }
    bool meterHealthy() const { return powerGood; }
    bool meterLocked() const { return powerLocked; }
    std::vector<Event> takeEvents();

private:
    Settings config;
    std::array<Outlet, 4> loads;
    std::array<Group, 2> thermal;
    std::vector<Event> events;
    bool powerGood = false;
    bool powerLocked = false;
    bool margin = false;
    uint8_t powerFailures = 0;
    uint8_t powerSuccesses = 0;
    uint8_t overLimit = 0;
    float power = 0;
    uint32_t marginSince = 0;
    int trial = -1;
    uint32_t trialSince = 0;
    bool sampledSinceOn = false;

    void updateGroup(size_t index, float temp, uint32_t now);
    void allOff(size_t first, size_t end);
    bool groupCanStart(size_t index) const;
    void workOnPower(uint32_t now);
    void shedLowest();
    int nextRecovery(uint32_t now) const;
};

} // namespace monitor
