#include "controller.h"

#include <cassert>
#include <cmath>
#include <cstring>
#include <iostream>

using monitor::Controller;

namespace {
bool accepted(const char* response) { return std::strcmp(response, "ok") == 0; }

void ready(Controller& controller) {
    for (uint32_t i = 1; i <= 3; ++i) controller.sample(i * 1000, 0, {{27, 28}});
}

void startFour(Controller& controller) {
    ready(controller);
    for (size_t i = 0; i < 4; ++i) {
        assert(accepted(controller.setOutlet(i, true, 3000 + i * 1000)));
        controller.sample(4000 + i * 1000, 120, {{27, 28}});
    }
}

void overloadAndRecovery() {
    Controller controller;
    startFour(controller);
    controller.sample(8000, 460, {{27, 28}});
    assert(controller.outlets()[3].relay);
    controller.sample(9000, 460, {{27, 28}});
    assert(!controller.outlets()[3].relay && controller.outlets()[2].relay);
    controller.sample(10000, 350, {{27, 28}});
    assert(!controller.outlets()[2].relay && controller.outlets()[1].relay);
    for (uint32_t t = 11000; t < 41000; t += 1000) controller.sample(t, 200, {{27, 28}});
    assert(!controller.outlets()[2].relay);
    controller.sample(41000, 200, {{27, 28}});
    assert(controller.outlets()[2].relay && !controller.outlets()[3].relay);
    assert(std::strcmp(controller.reason(2), "recovering") == 0);
    controller.sample(42000, 350, {{27, 28}});
    assert(!controller.outlets()[2].relay && controller.outlets()[2].requested);
    assert(controller.outlets()[1].relay);

    // Cancel the lower priority outlet and leave the rejected trial in its cooldown.
    assert(accepted(controller.setOutlet(3, false, 42000)));
    for (uint32_t t = 43000; t < 102000; t += 1000) controller.sample(t, 100, {{27, 28}});
    assert(!controller.outlets()[2].relay && !controller.outlets()[3].relay);
    controller.sample(102000, 100, {{27, 28}});
    assert(controller.outlets()[2].relay);
    controller.sample(103000, 220, {{27, 28}});
    controller.sample(104000, 220, {{27, 28}});
    assert(controller.outlets()[2].relay && !controller.outlets()[2].shed);
    assert(!controller.outlets()[3].relay && !controller.outlets()[3].requested);

    const auto events = controller.takeEvents();
    assert(events.size() == 3);
    assert(events[0].outlet == 4 && events[1].outlet == 3 && events[2].outlet == 3);
}

void overheatIsolation(int group) {
    Controller controller;
    startFour(controller);
    std::array<float, 2> temperatures{{27, 28}};
    temperatures[group] = 60;
    controller.sample(8000, 120, temperatures);
    for (size_t i = 0; i < 4; ++i) {
        assert(controller.outlets()[i].relay == (i / 2 != static_cast<size_t>(group)));
    }
    assert(!accepted(controller.setOutlet(group * 2, true, 8000)));
    assert(controller.buzzer());
    auto settings = controller.settings();
    settings.muted = true;
    controller.configure(settings);
    assert(!controller.buzzer() && controller.groups()[group].overheat);
    temperatures[group] = 57;
    for (uint32_t t = 9000; t < 39000; t += 1000) controller.sample(t, 120, temperatures);
    assert(!controller.groupResetReady(group, 38000));
    controller.sample(39000, 120, temperatures);
    assert(accepted(controller.resetGroup(group, 39000)));
    assert(!controller.outlets()[group * 2].relay);
    assert(accepted(controller.setOutlet(group * 2, true, 39000)));
}

void sensorFaultsAndRestart() {
    Controller controller;
    startFour(controller);
    controller.sample(8000, 100, {{NAN, 28}});
    controller.sample(9000, 100, {{NAN, 28}});
    assert(controller.outlets()[0].relay);
    controller.sample(10000, 100, {{NAN, 28}});
    assert(!controller.outlets()[0].relay && !controller.outlets()[1].relay);
    assert(controller.outlets()[2].relay && controller.outlets()[3].relay);
    assert(!accepted(controller.resetGroup(0, 10000)));

    for (uint32_t t = 11000; t <= 13000; t += 1000) controller.sample(t, NAN, {{27, 28}});
    assert(controller.meterLocked());
    for (const auto& load : controller.outlets()) assert(!load.relay && !load.requested);
    assert(!accepted(controller.resetPzem()));
    for (uint32_t t = 14000; t <= 16000; t += 1000) controller.sample(t, 0, {{27, 28}});
    assert(accepted(controller.resetPzem()));
    assert(accepted(controller.resetGroup(0, 16000)));
    for (const auto& load : controller.outlets()) assert(!load.relay);

    Controller restarted;
    restarted.configure(controller.settings());
    assert(!accepted(restarted.setOutlet(0, true, 0)));
    ready(restarted);
    for (const auto& load : restarted.outlets()) assert(!load.relay);
}
}

int main() {
    overloadAndRecovery();
    overheatIsolation(0);
    overheatIsolation(1);
    sensorFaultsAndRestart();
    std::cout << "Controller: overload, recovery, thermal isolation, faults and restart OK\n";
}
