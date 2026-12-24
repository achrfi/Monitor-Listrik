import 'dart:collection';

import 'package:material_ui/material_ui.dart';

import 'api.dart';
import 'design.dart';
import 'series.dart';
import 'trend.dart';

// One load and one common timeline/scale for the four outlet charts.
class OutletHistory extends StatefulWidget {
  const OutletHistory({
    super.key,
    required this.api,
    required this.state,
    required this.live,
    required this.outlet,
  });
  final MonitorApi api;
  final MonitorState state;
  final bool live;
  final Widget Function(int number, Widget history) outlet;
  @override
  State<OutletHistory> createState() => _OutletHistoryState();
}

class _OutletHistoryState extends State<OutletHistory> {
  final _rows = SplayTreeMap<int, Sample>();
  int _sequence = 0;
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(OutletHistory oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.live && !oldWidget.live) _load();
    final sample = widget.state.sample;
    if (sample != null && sample['id'] != oldWidget.state.sample?['id']) {
      _rows[sample['id']] = Sample(sample);
      _trim();
    }
  }

  void _trim() {
    if (_rows.isEmpty) return;
    final since = _rows.values.last.time - 3600000;
    while (_rows.isNotEmpty && _rows.values.first.time < since) {
      _rows.remove(_rows.firstKey());
    }
  }

  Future<void> _load() async {
    final sequence = ++_sequence;
    _error = null;
    _loading = true;
    _rows.clear();
    try {
      final data = await widget.api.history(1);
      if (!mounted || sequence != _sequence) return;
      for (final row in (data['samples'] as List).cast<Json>()) {
        _rows[row['id']] = Sample(row);
      }
      _trim();
    } on ApiException catch (error) {
      if (!mounted || sequence != _sequence) return;
      _error = error.message;
    }
    setState(() => _loading = false);
  }

  @override
  Widget build(BuildContext context) {
    final rows = _rows.values.toList(growable: false);
    final traces = [
      for (var i = 0; i < 4; i++) Trace(rows, Measure.temperature, i),
    ];
    final axis = ChartScale.forLines(traces);
    final trip = widget.live && widget.state.online
        ? widget.state.reported('trip')
        : null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (_error != null)
          TextButton(
            onPressed: () => setState(() {
              _load();
            }),
            child: Text('$_error Coba lagi'),
          ),
        CardGrid(
          minWidth: 335,
          children: [
            for (final (i, trace) in traces.indexed)
              widget.outlet(
                i + 1,
                _loading
                    ? const Text('Memuat aktivitas…', style: caption)
                    : _Activity(trace, axis, trip),
              ),
          ],
        ),
      ],
    );
  }
}

String _duration(int ms) {
  final seconds = ms ~/ 1000;
  if (seconds < 60) return '$seconds dtk';
  return '${seconds ~/ 60} mnt ${seconds % 60} dtk';
}

class _Activity extends StatelessWidget {
  const _Activity(this.line, this.axis, this.trip);
  final Trace line;
  final ChartScale? axis;
  final int? trip;

  @override
  Widget build(BuildContext context) {
    final index = line.probe!;
    int on = 0, observed = 0, changes = 0;
    Sample? previous, lastChange;
    for (final row in line.rows) {
      final before = previous?.relays?[index], now = row.relays?[index];
      if (previous != null && before != null && now != null) {
        final delta = row.time - previous.time;
        if (delta > 0 && delta < breakMs) {
          if (before != now) {
            changes++;
            lastChange = row;
          } else {
            observed += delta;
            if (now == 1) on += delta;
          }
        }
      }
      previous = row;
    }
    final scale = axis, limit = trip;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        IconLabel(
          icon: Icons.thermostat_rounded,
          color: cool,
          label:
              'Suhu · min ${readNumber(line.min, 1)} °C / maks ${readNumber(line.max, 1)} °C',
        ),
        const SizedBox(height: 10),
        if (scale != null && line.min != null) ...[
          if (limit != null && limit >= scale.low && limit <= scale.high)
            Text(
              '– – –  Batas saat ini $limit °C',
              style: caption.copyWith(color: danger),
            ),
          Semantics(
            label: 'Grafik suhu colokan ${index + 1} selama satu jam',
            child: Trend(
              lines: [line],
              axis: scale,
              limit: trip,
              compact: true,
            ),
          ),
        ] else
          const SizedBox(
            height: 143,
            child: Center(child: Text('Belum ada data suhu.', style: caption)),
          ),
        const Divider(height: 25),
        Text(
          'Relay ON: ${observed > 0 ? _duration(on) : '—'}',
          style: heading.copyWith(fontSize: 16),
        ),
        Text(
          'Terpantau: ${observed > 0 ? _duration(observed) : '—'} · ${observed > 0 || changes > 0 ? changes : '—'} perubahan',
          style: caption,
        ),
        if (lastChange != null)
          Text(
            'Terakhir ${switchText(lastChange.relays![index])} · ${localStamp(DateTime.fromMillisecondsSinceEpoch(lastChange.time))}',
            style: caption,
          ),
      ],
    );
  }
}
