import 'dart:collection';

import 'package:material_ui/material_ui.dart';

import 'api.dart';
import 'dashboard.dart';
import 'design.dart';
import 'series.dart';
import 'trend.dart';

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
  Measure _metric = Measure.power;
  int? _probe;
  final _samples = SplayTreeMap<int, Sample>();
  final _events = SplayTreeMap<int, Json>();
  String? _error;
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
    if (widget.live && !oldWidget.live) _load();
    final sample = widget.state.sample;
    final event = widget.state.event;
    if (sample != null && sample['id'] != oldWidget.state.sample?['id']) {
      _samples[sample['id']] = Sample(sample);
      _trim(_samples.values.last.time);
    }
    if (event != null && event['id'] != oldWidget.state.event?['id']) {
      _events[event['id']] = event;
      _trim(DateTime.parse(event['at']).millisecondsSinceEpoch);
    }
  }

  void _trim(int now) {
    final start = now - Duration(hours: _hours).inMilliseconds;
    while (_samples.isNotEmpty && _samples.values.first.time < start) {
      _samples.remove(_samples.firstKey());
    }
    while (_events.isNotEmpty &&
        (_events.length > 100 ||
            DateTime.parse(_events.values.first['at']).millisecondsSinceEpoch <
                start)) {
      _events.remove(_events.firstKey());
    }
  }

  Future<void> _load() async {
    final sequence = ++_request;
    _loaded = false;
    _samples.clear();
    _events.clear();
    _error = null;
    try {
      final data = await widget.api.history(_hours);
      if (!mounted || sequence != _request) return;
      // Keep SSE frames that arrived while the history request was in flight.
      for (final sample in (data['samples'] as List).cast<Json>()) {
        _samples[sample['id']] = Sample(sample);
      }
      for (final event in (data['events'] as List).cast<Json>()) {
        _events[event['id']] = event;
      }
      if (_samples.isNotEmpty) _trim(_samples.values.last.time);
      setState(() => _loaded = true);
    } on ApiException catch (error) {
      if (mounted && sequence == _request) {
        setState(() => _error = error.message);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final rows = _samples.values.toList(growable: false);
    final temperature = _metric == Measure.temperature;
    final lines = temperature
        ? [for (var i = 0; i < 4; i++) Trace(rows, _metric, i)]
        : [Trace(rows, _metric)];
    final limit =
        widget.live && widget.state.online && _metric != Measure.energy
        ? widget.state.reported(temperature ? 'trip' : 'batas')
        : null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Panel(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              LayoutBuilder(
                builder: (context, box) {
                  final wide =
                      box.maxWidth >= 620 &&
                      MediaQuery.textScalerOf(context).scale(15) <= 18;
                  Widget tabs(
                    List<String> labels,
                    int selected,
                    void Function(int) choose, {
                    bool filled = false,
                  }) => Container(
                    decoration: BoxDecoration(
                      color: filled ? night : null,
                      borderRadius: corners,
                    ),
                    padding: EdgeInsets.all(filled ? 4 : 0),
                    child: Row(
                      children: [
                        for (final (i, label) in labels.indexed)
                          Expanded(
                            child: Semantics(
                              selected: i == selected,
                              child: TextButton(
                                style: TextButton.styleFrom(
                                  foregroundColor: i == selected
                                      ? (filled ? ink : amber)
                                      : mutedInk,
                                  backgroundColor: i == selected
                                      ? (filled
                                            ? raised
                                            : amber.withValues(alpha: .1))
                                      : Colors.transparent,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 4,
                                  ),
                                ),
                                onPressed: () => choose(i),
                                child: Text(
                                  label,
                                  style: const TextStyle(fontSize: 14),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  );
                  final metrics = tabs(
                    [for (final m in Measure.values) m.label],
                    _metric.index,
                    (i) => setState(() {
                      _metric = Measure.values[i];
                      _probe = null;
                    }),
                    filled: true,
                  );
                  const hours = [1, 6, 24];
                  final periods = tabs(
                    [for (final h in hours) '$h jam'],
                    hours.indexOf(_hours),
                    (i) {
                      if (hours[i] != _hours) {
                        setState(() {
                          _hours = hours[i];
                          _load();
                        });
                      }
                    },
                  );
                  return wide
                      ? Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            SizedBox(width: 328, child: metrics),
                            SizedBox(width: 255, child: periods),
                          ],
                        )
                      : Column(
                          children: [
                            metrics,
                            const SizedBox(height: 6),
                            periods,
                          ],
                        );
                },
              ),
              const Divider(height: 31),
              if (_error != null) ...[
                StatusLabel(label: _error!, warning: true),
                TextButton(
                  onPressed: () => setState(() {
                    _load();
                  }),
                  child: const Text('Coba lagi'),
                ),
              ] else if (!_loaded)
                const Text('Memuat riwayat…', style: caption)
              else
                _Readings(
                  key: ValueKey((_hours, _metric)),
                  lines: lines,
                  probe: _probe,
                  limit: limit,
                  choose: (i) =>
                      setState(() => _probe = i == _probe ? null : i),
                ),
            ],
          ),
        ),
        if (_loaded) ...[
          const SectionTitle('Kejadian', icon: Icons.history_rounded),
          Panel(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (_events.isEmpty)
                  const Text(
                    'Belum ada kejadian pada rentang waktu ini.',
                    style: caption,
                  ),
                for (final event in _events.values.toList().reversed) ...[
                  if (event['id'] != _events.lastKey())
                    const Divider(height: 1),
                  EventRow(event),
                ],
              ],
            ),
          ),
        ],
      ],
    );
  }
}

class _Readings extends StatefulWidget {
  const _Readings({
    super.key,
    required this.lines,
    required this.probe,
    required this.limit,
    required this.choose,
  });
  final List<Trace> lines;
  final int? probe, limit;
  final ValueChanged<int> choose;
  @override
  State<_Readings> createState() => _ReadingsState();
}

class _ReadingsState extends State<_Readings> {
  int? _time;
  @override
  void didUpdateWidget(_Readings oldWidget) {
    super.didUpdateWidget(oldWidget);
    final rows = widget.lines.first.rows;
    if (rows.isEmpty || (_time != null && _time! < rows.first.time)) {
      _time = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final all = widget.lines;
    final probe = widget.probe;
    final visible = probe == null ? all : [all[probe]];
    final line = visible.first;
    final rows = line.rows;
    final metric = line.measure;
    final axis = ChartScale.forLines(visible);
    final limit = widget.limit;
    final showLimitLine =
        limit != null &&
        axis != null &&
        axis.low <= limit &&
        limit <= axis.high;
    final selected = _time;
    final row = selected == null
        ? rows.lastOrNull
        : nearestSample(rows, selected);
    final date = selected ?? row?.time;
    final title = switch (metric) {
      Measure.power => 'Daya aktif total',
      Measure.energy => 'Energi kumulatif',
      Measure.temperature =>
        probe == null ? 'Suhu per colokan' : 'Suhu Colokan ${probe + 1}',
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          spacing: 12,
          runSpacing: 5,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            IconLabel(
              icon: switch (metric) {
                Measure.power => Icons.bolt_rounded,
                Measure.energy => Icons.electric_meter_outlined,
                Measure.temperature => Icons.thermostat_rounded,
              },
              label: '$title · ${metric.unit}',
              color: traceColor(line),
            ),
            if (limit != null)
              Text(
                '${showLimitLine ? "– – –  " : ""}Batas saat ini $limit ${metric.unit}',
                style: caption.copyWith(
                  color: showLimitLine ? danger : mutedInk,
                ),
              ),
          ],
        ),
        const SizedBox(height: 12),
        if (metric == Measure.temperature) ...[
          CardGrid(
            minWidth: 115,
            gap: 8,
            children: [
              for (final (i, trace) in all.indexed)
                Semantics(
                  selected: probe == i,
                  child: OutlinedButton(
                    onPressed: () => widget.choose(i),
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(
                        vertical: 8,
                        horizontal: 8,
                      ),
                      backgroundColor: probe == i
                          ? probes[i].withValues(alpha: .12)
                          : Colors.transparent,
                      side: BorderSide(color: probe == i ? probes[i] : border),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            ProbeSymbol(i),
                            const SizedBox(width: 6),
                            Flexible(
                              child: Text('Colokan ${i + 1}', style: caption),
                            ),
                          ],
                        ),
                        Text(
                          trace.format(row == null ? null : trace.value(row)),
                          style: heading.copyWith(color: probes[i]),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            probe == null
                ? 'Pilih colokan untuk melihat satu grafik.'
                : 'Ketuk Colokan ${probe + 1} lagi untuk membandingkan semua.',
            style: caption,
          ),
          const SizedBox(height: 8),
        ],
        if (axis == null)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 24),
            child: Text(
              'Belum ada sampel valid pada rentang waktu ini.',
              style: caption,
            ),
          )
        else ...[
          if (visible.length == 1) ...[
            LayoutBuilder(
              builder: (context, box) {
                final long =
                    line.format(line.max).length > 9 ||
                    MediaQuery.textScalerOf(context).scale(15) > 17;
                final stacked = box.maxWidth < (long ? 390 : 310);
                Widget stat(
                  String label,
                  num? value,
                  Color color, {
                  bool primary = false,
                }) => Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(label, style: caption),
                    const SizedBox(height: 2),
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        line.format(value),
                        style: numberStyle.copyWith(
                          fontSize: primary ? 27 : 19,
                          color: color,
                        ),
                      ),
                    ),
                  ],
                );
                final latest = stat(
                  selected == null ? 'Terakhir' : 'Pilihan',
                  row == null ? null : line.value(row),
                  traceColor(line),
                  primary: true,
                );
                final ranges = Row(
                  children: [
                    Expanded(child: stat('Minimum', line.min, ink)),
                    Expanded(child: stat('Maksimum', line.max, ink)),
                  ],
                );
                return stacked
                    ? Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [latest, const SizedBox(height: 8), ranges],
                      )
                    : Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(flex: 4, child: latest),
                          Expanded(flex: 7, child: ranges),
                        ],
                      );
              },
            ),
            const SizedBox(height: 14),
          ],
          Semantics(
            label: 'Grafik $title, ${metric.unit}',
            child: Trend(
              lines: visible,
              axis: axis,
              limit: limit,
              cursor: selected,
              inspect: (ms) {
                if (_time != ms) setState(() => _time = ms);
              },
            ),
          ),
          const Divider(height: 20),
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            spacing: 8,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (date != null)
                Text(
                  '${row == null
                      ? 'Jeda data'
                      : selected == null
                      ? 'Terakhir'
                      : 'Pilihan'} · ${localStamp(DateTime.fromMillisecondsSinceEpoch(date))}',
                  style: caption,
                ),
              if (selected != null)
                TextButton(
                  onPressed: () => setState(() => _time = null),
                  child: const Text('Ke terbaru'),
                )
              else
                const Text(
                  'Ketuk atau geser grafik untuk melihat nilai.',
                  style: caption,
                ),
            ],
          ),
        ],
      ],
    );
  }
}
