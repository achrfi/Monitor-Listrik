import 'api.dart';

// Decisions here affect operator warnings only. The ESP32 owns protection.
class Hazards {
  const Hazards._(this.level, this.hot, this.power, this.heat);
  static const clear = Hazards._(0, 0, '', '');
  static const warningPercent = 90;
  final int level; // 0 normal, 1 near limit, 2 at limit or firmware overload
  // Bits 0–3: measured outlets; bit 4: unlocalized firmware alarm.
  final int hot;
  final String power, heat;
  bool get active => level > 0 || hot != 0;
  String get title => [
    if (hot != 0) 'Suhu tinggi',
    if (level == 2) 'Batas daya tercapai',
    if (level == 1) 'Daya mendekati batas',
  ].join(' · ');
  String get detail =>
      [if (heat.isNotEmpty) heat, if (power.isNotEmpty) power].join(' ');

  static Hazards from(MonitorState state) {
    final sample = state.sample;
    if (!state.online || sample == null) return clear;
    final watts = sample['p'] as num?;
    final limit = state.reported('batas');
    final trip = state.reported('trip');
    final alarm = sample['alarm'];
    var level = 0;
    var power = '';
    if (watts != null &&
        limit != null &&
        watts * 100 >= limit * warningPercent) {
      level = watts >= limit ? 2 : 1;
      power = '${readNumber(watts, 1)} W dari $limit W. Kurangi beban.';
    }
    if (alarm == 3) {
      level = 2;
      if (power.isEmpty) {
        power = 'ESP32 melaporkan beban berlebih. Kurangi beban.';
      }
    }
    var hot = 0;
    final readings = <String>[];
    final temps = sample['t'] as List;
    for (final (i, t) in temps.indexed) {
      if (trip != null && t is num && t >= trip) {
        hot |= 1 << i;
        readings.add('Colokan ${i + 1}: ${readNumber(t, 1)} °C');
      }
    }
    if (hot == 0 && alarm == 4) hot = 16;
    final heat = hot == 0
        ? ''
        : hot == 16
        ? 'ESP32 melaporkan suhu tinggi. Periksa semua colokan.'
        : '${readings.join(' · ')}. Batas $trip °C.';
    return Hazards._(level, hot, power, heat);
  }
}

// Rearm below the threshold to prevent repeated sounds on noisy readings.
class AlarmLatch {
  int _power = 0, _hot = 0;

  bool update(MonitorState state, Hazards current) {
    if (!state.online || state.sample == null) return false;
    final sample = state.sample!;
    final watts = sample['p'] as num?;
    final limit = state.reported('batas');
    final trip = state.reported('trip');
    final newPower = current.level > _power;
    final newHeat = (current.hot & ~_hot) != 0;
    if (newPower) _power = current.level;
    if (watts != null && limit != null && sample['alarm'] != 3) {
      if (watts * 100 < limit * 85) {
        _power = 0;
      } else if (_power == 2 && watts * 100 < limit * 95) {
        _power = 1;
      }
    }
    _hot |= current.hot;
    if (sample['alarm'] != 4) _hot &= 15;
    for (final (i, t) in (sample['t'] as List).indexed) {
      if (t is num && trip != null && t < trip - 2) _hot &= ~(1 << i);
    }
    return newPower || newHeat;
  }
}
