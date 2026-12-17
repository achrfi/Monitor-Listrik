import 'dart:collection';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'api.dart';
import 'dashboard.dart';
import 'design.dart';

class HistoryPage extends StatefulWidget {
  const HistoryPage({
    super.key,
    required this.api,
    required this.state,
    required this.live,
  });

  final MonitorApi api;
  final MonitorState state;
  final bool live;

  @override
  State<HistoryPage> createState() => _HistoryPageState();
}

class _HistoryPageState extends State<HistoryPage> {
  int _hours = 1;
  bool _energy = false;
  Object? _error;
  final _samples = SplayTreeMap<int, Json>();
  final _events = SplayTreeMap<int, Json>();
  bool _loaded = false;
  int _request = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(HistoryPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.live && !oldWidget.live) _load(clear: true);
    final sample = widget.state.sample;
    final event = widget.state.event;
    if (sample != null && sample['id'] != oldWidget.state.sample?['id']) {
      _samples[sample['id']] = sample;
      _trim(DateTime.parse(sample['at']));
    }
    if (event != null && event['id'] != oldWidget.state.event?['id']) {
      _events[event['id']] = event;
      _trim(DateTime.parse(event['at']));
    }
  }

  void _trim(DateTime now) {
    final start = now.subtract(Duration(hours: _hours));
    for (final entries in [_samples, _events]) {
      while (entries.isNotEmpty &&
          DateTime.parse(entries.values.first['at']).isBefore(start)) {
        entries.remove(entries.firstKey());
      }
    }
    while (_events.length > 100) {
      _events.remove(_events.firstKey());
    }
  }

  Future<void> _load({bool clear = false}) async {
    final sequence = ++_request;
    if (clear) {
      setState(() {
        _loaded = false;
        _samples.clear();
        _events.clear();
        _error = null;
      });
    }
    try {
      final data = await widget.api.history(_hours);
      if (mounted && sequence == _request) {
        setState(() {
          // Merge by SQLite id so a simultaneous SSE sample is not lost or duplicated.
          for (final sample in (data['samples'] as List).cast<Json>()) {
            _samples[sample['id']] = sample;
          }
          for (final event in (data['events'] as List).cast<Json>()) {
            _events[event['id']] = event;
          }
          _loaded = true;
          _error = null;
        });
      }
    } on ApiException catch (error) {
      if (mounted && sequence == _request) setState(() => _error = error);
    }
  }

  @override
  Widget build(BuildContext context) {
    final key = _energy ? 'e' : 'p';
    final unit = _energy ? 'kWh' : 'W';
    final values = [
      for (final sample in _samples.values)
        _Point(
          DateTime.parse(sample['at'] as String),
          (sample[key] as num?)?.toDouble(),
        ),
    ];
    final hasValues = values.any((point) => point.value != null);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const PageTitle('Riwayat'),
        const SizedBox(height: 12),
        Panel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                spacing: 12,
                runSpacing: 10,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Wrap(
                    children: [
                      for (final hours in [1, 6, 24])
                        TabLink(
                          '$hours jam',
                          selected: _hours == hours,
                          onPressed: () {
                            if (hours == _hours) return;
                            setState(() => _hours = hours);
                            _load(clear: true);
                          },
                        ),
                    ],
                  ),
                  Wrap(
                    children: [
                      for (final energy in [false, true])
                        TabLink(
                          energy ? 'Energi' : 'Daya',
                          selected: _energy == energy,
                          onPressed: () => setState(() => _energy = energy),
                        ),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 20),
              if (_error != null)
                StatusLabel(label: _error.toString(), warning: true),
              if (!_loaded && _error == null)
                const Text('[…] Memuat riwayat', style: caption)
              else if (_loaded && !hasValues)
                const Text('Belum ada sampel valid pada rentang waktu ini.')
              else if (hasValues) ...[
                Text(
                  _energy ? 'Energi kumulatif · kWh' : 'Daya aktif total · W',
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 8),
                Semantics(
                  label:
                      'Grafik $unit. Pembacaan terakhir ${readNumber(values.last.value, _energy ? 3 : 1)} $unit.',
                  child: SizedBox(
                    height: 190,
                    child: CustomPaint(painter: _Chart(values, _energy)),
                  ),
                ),
                const SizedBox(height: 6),
                Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  spacing: 12,
                  children: [
                    Text(localStamp(values.first.at), style: caption),
                    Text(localStamp(values.last.at), style: caption),
                  ],
                ),
              ],
            ],
          ),
        ),
        const SectionTitle('Kejadian'),
        Panel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (_loaded && _events.isEmpty)
                const Text('Belum ada kejadian pada rentang waktu ini.'),
              for (final event in _events.values.toList().reversed)
                EventRow(event),
            ],
          ),
        ),
      ],
    );
  }
}

class _Point {
  const _Point(this.at, this.value);

  final DateTime at;
  final double? value;
}

class _Chart extends CustomPainter {
  const _Chart(this.points, this.energy);

  final List<_Point> points;
  final bool energy;

  @override
  void paint(Canvas canvas, Size size) {
    const left = 80.0;
    final width = math.max(1.0, size.width - left - 8);
    final height = size.height - 16;
    final maximum = points.fold(
      0.0,
      (max, point) => math.max(max, point.value ?? 0),
    );
    final top = maximum > 0 ? maximum * 1.08 : 1.0;
    final grid = Paint()..color = border;
    for (var i = 0; i <= 4; i++) {
      final y = 8 + height * i / 4;
      canvas.drawLine(Offset(left, y), Offset(left + width, y), grid);
      final text = TextPainter(
        text: TextSpan(
          text: readNumber(top * (1 - i / 4), energy ? 3 : 0),
          style: const TextStyle(
            fontFamily: mono,
            color: mutedInk,
            fontSize: 12,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout(maxWidth: left - 3);
      text.paint(canvas, Offset(0, y - 6));
      text.dispose();
    }

    final length = math.max(
      1,
      points.last.at.difference(points.first.at).inMilliseconds,
    );
    final line = Paint()
      ..color = bodyInk
      ..strokeWidth = 1.5;
    Offset? previous;
    DateTime? previousAt;
    for (final point in points) {
      final value = point.value;
      if (value == null) {
        previous = null;
        continue;
      }
      final x =
          left +
          width * point.at.difference(points.first.at).inMilliseconds / length;
      final y = 8 + height * (1 - value / top);
      final offset = Offset(x, y);
      if (previous != null &&
          previousAt != null &&
          point.at.difference(previousAt).inMilliseconds < 6000) {
        canvas.drawLine(previous, offset, line);
      } else {
        canvas.drawCircle(offset, 3, line);
      }
      previous = offset;
      previousAt = point.at;
    }
  }

  @override
  bool shouldRepaint(covariant _Chart oldDelegate) =>
      points != oldDelegate.points || energy != oldDelegate.energy;
}
