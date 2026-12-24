// From app/: dart test/series_check.dart
import 'package:monitor_listrik/series.dart';

void expect(bool value, String name) {
  if (!value) throw StateError(name);
}

Sample row(int ms, num? watts, num? energy, List<num?> temps) => Sample({
  'at': DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true).toIso8601String(),
  'p': watts,
  'e': energy,
  't': temps,
});

void main() {
  final rows = [
    row(0, 0, 3280.001, [30, 32, 55, null]),
    row(2000, 900, 3280.002, [30.1, 32, 57, null]),
    row(8000, null, null, [29, 31, null, null]),
  ];
  expect(nearestSample(rows, -1) == null, 'before start');
  expect(nearestSample(rows, 1400) == rows[1], 'nearest');
  expect(nearestSample(rows, 2000) == rows[1], 'exact before gap');
  expect(nearestSample(rows, 3000) == null, '6s gap');
  expect(nearestSample(rows, 8000) == rows.last, 'exact after gap');
  final probes = [
    for (var i = 0; i < 4; i++) Trace(rows, Measure.temperature, i),
  ];
  expect(ChartScale.forLines([probes.last]) == null, 'missing sensor');
  final combined = ChartScale.forLines(probes)!;
  expect(combined.low <= 29 && combined.high >= 57, 'all sensors on one scale');
  expect(ChartScale.forLines([probes.first])!.high < combined.high, 'isolate');
  final power = Trace(rows, Measure.power);
  expect(
    power.min == 0 && power.max == 900 && power.value(rows.last) == null,
    'empty is not zero',
  );
  final energy = ChartScale.forLines([Trace(rows, Measure.energy)])!;
  expect(
    energy.low <= 3280.001 && energy.high >= 3280.002 && energy.step <= .01,
    'kWh precision',
  );
  for (final v in [0, 0.1, 8, 900, 1234, 2000]) {
    final scale = ChartScale.forLines([
      Trace([row(0, v, null, [])], Measure.power),
    ])!;
    expect(
      scale.low == 0 && scale.high >= v && scale.count <= 6 && scale.step > 0,
      'scale for $v',
    );
  }
}
