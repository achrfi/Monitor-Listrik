// From app/: dart test/hazards_check.dart
import 'package:monitor_listrik/api.dart';
import 'package:monitor_listrik/hazards.dart';

MonitorState frame(
  num? watts, {
  int limit = 900,
  int trip = 55,
  int alarm = 0,
  List<num?> temps = const [30, 31, null, 32],
  bool fresh = true,
  bool broker = true,
  bool config = true,
}) => MonitorState({
  'broker': broker,
  'status': 'online',
  'fresh': fresh,
  'konfig': config ? {'batas': limit, 'trip': trip, 'mute': 1} : null,
  'telemetri': {'p': watts, 't': temps, 'alarm': alarm},
});

void main() {
  final latch = AlarmLatch();
  var checks = 0;
  void check(MonitorState sample, int level, int hot, bool ring) {
    final risk = Hazards.from(sample);
    final triggered = latch.update(sample, risk);
    checks++;
    if (risk.level != level || risk.hot != hot || triggered != ring) {
      throw StateError('Check $checks: ${risk.level}, ${risk.hot}, $triggered');
    }
  }

  check(frame(null, alarm: 1), 0, 0, false);
  check(frame(910, fresh: false, alarm: 4), 0, 0, false);
  check(frame(910, broker: false), 0, 0, false);
  check(frame(910, config: false), 0, 0, false);
  check(frame(809.9), 0, 0, false);
  check(frame(810), 1, 0, true);
  check(frame(850), 1, 0, false);
  check(frame(809), 0, 0, false);
  check(frame(811), 1, 0, false);
  check(frame(900), 2, 0, true);
  check(frame(902, alarm: 3), 2, 0, false);
  check(frame(899), 1, 0, false);
  check(frame(900), 2, 0, false);
  check(frame(840), 1, 0, false);
  check(frame(920), 2, 0, true);
  check(frame(764), 0, 0, false);
  check(frame(450, limit: 500), 1, 0, true);
  check(frame(470, limit: 500, temps: [55, 54, 58, null]), 1, 5, true);
  check(frame(null, temps: [55, 55, 58, null], alarm: 4), 0, 7, true);
  check(frame(null, temps: [55, 55, 58, null], alarm: 4), 0, 7, false);
  check(frame(0, temps: [54, null, 54, null]), 0, 0, false);
  check(frame(0, temps: [55, 55, 55, 30]), 0, 7, false);
  check(frame(0), 0, 0, false);
  check(frame(0, trip: 50, temps: [50, 32, null, 32]), 0, 1, true);
  check(frame(0), 0, 0, false);
  check(frame(null, alarm: 4, config: false), 0, 16, true);
  check(frame(null, alarm: 4, config: false), 0, 16, false);
  check(frame(0, alarm: 3), 2, 0, true);
  // ignore: avoid_print
  print('$checks alarm threshold, freshness and rearm checks passed.');
}
