import 'dart:math' as math;

import 'api.dart';

// One timestamp per telemetry frame, shared by all traces and the cursor.
class Sample {
  Sample(Json row)
    : time = DateTime.parse(row['at']).millisecondsSinceEpoch,
      power = row['p'] as num?,
      energy = row['e'] as num?,
      temps = row['t'] as List?,
      relays = row['relay'] as List?;

  final int time;
  final num? power, energy;
  final List? temps, relays;
  num? temperature(int index) => temps?[index] as num?;
}

enum Measure {
  power('Daya', 'W', 1),
  energy('Energi', 'kWh', 3),
  temperature('Suhu', '°C', 1);

  const Measure(this.label, this.unit, this.digits);
  final String label, unit;
  final int digits;
}

class Trace {
  Trace(this.rows, this.measure, [this.probe]) {
    for (final row in rows) {
      final v = value(row);
      if (v == null) continue;
      if (min == null || v < min!) min = v;
      if (max == null || v > max!) max = v;
    }
  }
  final List<Sample> rows;
  final Measure measure;
  final int? probe;
  num? min, max;
  num? value(Sample row) => switch (measure) {
    Measure.power => row.power,
    Measure.energy => row.energy,
    Measure.temperature => row.temperature(probe!),
  };
  String format(num? v) => '${readNumber(v, measure.digits)} ${measure.unit}';
}

const breakMs = 6000;

// Snap only to actual readings. A long outage must not look like live data.
Sample? nearestSample(List<Sample> rows, int time) {
  if (rows.isEmpty || time < rows.first.time || time > rows.last.time) {
    return null;
  }
  var lo = 0, hi = rows.length - 1;
  while (lo < hi) {
    final mid = (lo + hi) ~/ 2;
    if (rows[mid].time <= time) {
      lo = mid + 1;
    } else {
      hi = mid;
    }
  }
  final right = rows[lo];
  if (right.time == time || lo == 0) return right;
  final left = rows[lo - 1];
  if (left.time == time) return left;
  if (right.time - left.time >= breakMs) return null;
  return time - left.time < right.time - time ? left : right;
}

class ChartScale {
  const ChartScale(this.low, this.step, this.count, this.digits);
  final double low, step;
  final int count, digits;
  double get high => low + count * step;
  double fraction(num v) => (v - low) / (high - low);

  // Round in meter resolution units to avoid duplicate ticks for small kWh changes.
  static ChartScale? forLines(List<Trace> lines) {
    final data = lines.where((line) => line.min != null);
    if (data.isEmpty) return null;
    final metric = data.first.measure;
    final factor = metric == Measure.energy ? 1000 : 10;
    var min = data.map((line) => line.min!).reduce(math.min);
    final max = data.map((line) => line.max!).reduce(math.max);
    if (metric == Measure.power) min = 0;
    final floorSpan = metric == Measure.temperature ? 40 : 4;
    final span = math.max(floorSpan, ((max - min) * factor).ceil());
    final middle = (min + max) * factor / 2;
    var start = (middle - span * .55).floor();
    if (metric != Measure.temperature) start = math.max(0, start);
    final end = (middle + span * .55).ceil();
    var magnitude = 1;
    while (end - start > 50 * magnitude) {
      magnitude *= 10;
    }
    final step = [
      magnitude,
      2 * magnitude,
      if (magnitude >= 10) 25 * magnitude ~/ 10,
      5 * magnitude,
      10 * magnitude,
    ].firstWhere((n) => n * 5 >= end - start);
    final base = (start / step).floor() * step;
    final count = ((end - base) / step).ceil();
    return ChartScale(
      base / factor,
      step / factor,
      count,
      metric == Measure.energy
          ? 3
          : step % factor == 0
          ? 0
          : 1,
    );
  }
}
