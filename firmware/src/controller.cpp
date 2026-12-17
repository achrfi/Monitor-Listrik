#include "controller.h"

#include <cmath>
#include <utility>

namespace monitor {
namespace {
constexpr uint32_t stableTime = 30000;
constexpr uint32_t retryTime = 60000;
constexpr uint32_t trialTime = 2000;
constexpr float coolMargin = 3;
constexpr uint8_t readinessSamples = 3;

void increment(uint8_t& count, uint8_t limit) {
    if (count < limit) ++count;
}
}

void Controller::configure(const Settings& next) {
    if (next.powerLimit != config.powerLimit || next.simulationWatts != config.simulationWatts) {
        margin = false;
        overLimit = 0;
        sampledSinceOn = false;
    }
    if (next.tempLimit != config.tempLimit) {
        for (auto& group : thermal) group.cool = false;
    }
    config = next;
}

std::vector<Event> Controller::takeEvents() {
    std::vector<Event> pending;
    pending.swap(events);
    return pending;
}

void Controller::allOff(size_t first, size_t end) {
    for (size_t i = first; i < end; ++i) {
        loads[i] = Outlet{};
        if (trial == static_cast<int>(i)) trial = -1;
    }
}

void Controller::updateGroup(size_t index, float temp, uint32_t now) {
    auto& group = thermal[index];
    group.healthy = std::isfinite(temp) && temp >= -55 && temp <= 125;
    if (!group.healthy) {
        group.good = 0;
        group.cool = false;
        increment(group.bad, readinessSamples);
        if (group.bad == readinessSamples && !group.sensorFault) {
            group.sensorFault = true;
            allOff(index * 2, index * 2 + 2);
            events.push_back({"sensor_error", 0, static_cast<int>(index + 1)});
        }
        return;
    }

    group.bad = 0;
    increment(group.good, readinessSamples);
    group.temperature = temp;
    if (temp >= config.tempLimit && !group.overheat) {
        group.overheat = true;
        allOff(index * 2, index * 2 + 2);
        events.push_back({"overheat", 0, static_cast<int>(index + 1)});
    }

    if (temp <= config.tempLimit - coolMargin) {
        if (!group.cool) group.coolSince = now;
        group.cool = true;
    } else {
        group.cool = false;
    }
}

void Controller::sample(uint32_t now, float watts, const std::array<float, 2>& temperatures) {
    sampledSinceOn = true;
    for (size_t i = 0; i < thermal.size(); ++i) updateGroup(i, temperatures[i], now);

    powerGood = std::isfinite(watts) && watts >= 0;
    if (!powerGood) {
        powerSuccesses = 0;
        overLimit = 0;
        margin = false;
        if (trial >= 0) {
            auto& load = loads[trial];
            load.relay = false;
            load.coolingDown = true;
            load.failedAt = now;
            trial = -1;
        }
        increment(powerFailures, readinessSamples);
        if (powerFailures == readinessSamples && !powerLocked) {
            powerLocked = true;
            allOff(0, loads.size());
            events.push_back({"pzem_error"});
        }
        return;
    }

    powerFailures = 0;
    increment(powerSuccesses, readinessSamples);
    power = watts;
    if (!powerLocked) workOnPower(now);
}

void Controller::workOnPower(uint32_t now) {
    if (trial >= 0) {
        auto& load = loads[trial];
        if (power > config.powerLimit || !groupCanStart(trial / 2)) {
            load.relay = false;
            load.coolingDown = true;
            load.failedAt = now;
            if (power > config.powerLimit) events.push_back({"overload", trial + 1});
            trial = -1;
        } else if (now - trialSince >= trialTime) {
            load.shed = false;
            trial = -1;
            if (power < config.powerLimit * .9f) {
                margin = true;
                marginSince = now;
            }
        }
        return;
    }

    if (power > config.powerLimit) {
        margin = false;
        increment(overLimit, 2);
        if (overLimit == 2) {
            shedLowest();
            // The next sample, taken after opening the relay, determines if more shedding is needed.
            overLimit = 1;
        }
        return;
    }

    overLimit = 0;
    if (power >= config.powerLimit * .9f) {
        margin = false;
        return;
    }
    if (!margin) {
        marginSince = now;
        margin = true;
    }
    if (powerSuccesses < readinessSamples || now - marginSince < stableTime) return;
    const int candidate = nextRecovery(now);
    if (candidate < 0) return;
    loads[candidate].relay = true;
    loads[candidate].coolingDown = false;
    trial = candidate;
    trialSince = now;
    margin = false;
}

void Controller::shedLowest() {
    int lowest = -1;
    for (size_t i = 0; i < loads.size(); ++i) {
        if (loads[i].relay && (lowest < 0 || config.priority[i] <= config.priority[lowest])) {
            lowest = i;
        }
    }
    if (lowest < 0) return;
    loads[lowest].relay = false;
    loads[lowest].shed = true;
    events.push_back({"overload", lowest + 1});
}

int Controller::nextRecovery(uint32_t now) const {
    int best = -1;
    for (size_t i = 0; i < loads.size(); ++i) {
        const auto& load = loads[i];
        const bool waiting = load.coolingDown && now - load.failedAt < retryTime;
        if (!load.requested || !load.shed || waiting || !groupCanStart(i / 2)) continue;
        if (best < 0 || config.priority[i] > config.priority[best]) best = i;
    }
    return best;
}

bool Controller::groupCanStart(size_t index) const {
    const auto& group = thermal[index];
    return group.healthy && group.good == readinessSamples && !group.overheat
        && !group.sensorFault && group.temperature < config.tempLimit;
}

const char* Controller::setOutlet(size_t index, bool on, uint32_t now) {
    auto& load = loads[index];
    if (!on) {
        allOff(index, index + 1);
        return "ok";
    }
    if (powerLocked) return "pzem_locked";
    const auto& group = thermal[index / 2];
    if (group.overheat || group.sensorFault) return "group_locked";
    if (!powerGood || powerSuccesses != readinessSamples || !groupCanStart(index / 2)) return "warming_up";
    if (trial >= 0 || !sampledSinceOn) return "busy";
    if (load.relay) return "ok";
    if (power >= config.powerLimit) return "power_limit";
    if (load.coolingDown && now - load.failedAt < retryTime) return "retry_wait";
    load = Outlet{};
    load.requested = true;
    load.relay = true;
    margin = false;
    sampledSinceOn = false;
    return "ok";
}

bool Controller::groupResetReady(size_t index, uint32_t now) const {
    const auto& group = thermal[index];
    if (!group.overheat && !group.sensorFault) return false;
    if (group.good != readinessSamples || group.temperature >= config.tempLimit) return false;
    return !group.overheat || (group.cool && now - group.coolSince >= stableTime);
}

const char* Controller::resetGroup(size_t index, uint32_t now) {
    auto& group = thermal[index];
    if (!group.overheat && !group.sensorFault) return "ok";
    if (group.good != readinessSamples) return "sensor_unhealthy";
    if (!groupResetReady(index, now)) return "not_cooled";
    group.overheat = false;
    group.sensorFault = false;
    return "ok";
}

bool Controller::pzemResetReady() const {
    if (!powerLocked || powerSuccesses != readinessSamples) return false;
    for (const auto& group : thermal) {
        if (group.good != readinessSamples || group.temperature >= config.tempLimit) return false;
    }
    return true;
}

const char* Controller::resetPzem() {
    if (!powerLocked) return "ok";
    if (powerSuccesses != readinessSamples) return "sensor_unhealthy";
    if (!pzemResetReady()) return "not_cooled";
    powerLocked = false;
    return "ok";
}

bool Controller::buzzer() const {
    if (config.muted) return false;
    if (powerLocked || (powerGood && power > config.powerLimit)) return true;
    for (const auto& group : thermal) if (group.overheat || group.sensorFault) return true;
    return false;
}

const char* Controller::reason(size_t index) const {
    if (powerLocked) return "pzem_error";
    const auto& group = thermal[index / 2];
    if (group.overheat) return "overheat";
    if (group.sensorFault) return "sensor_error";
    if (trial == static_cast<int>(index)) return "recovering";
    if (loads[index].relay) return "on";
    if (loads[index].shed) return "overload";
    return "manual_off";
}

} // namespace monitor
