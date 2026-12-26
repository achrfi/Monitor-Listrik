import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'api.dart';
import 'billing.dart';
import 'design.dart';
import 'hazards.dart';
import 'outlet_history.dart';
import 'trend.dart';

String reading(Object? value, String unit, [int digits = 1]) =>
    '${readNumber(value, digits)}${unit.isEmpty ? '' : ' $unit'}';

class ConnectionLine extends StatelessWidget {
  const ConnectionLine({super.key, required this.state, required this.live});
  final MonitorState state;
  final bool live;
  @override
  Widget build(BuildContext context) {
    final broker = live && state.broker;
    final online = live && state.online;
    final waiting =
        broker && state.json['status'] != 'offline' && state.sample == null;
    final age = state.json['age_seconds'] as int?;
    return Column(
      crossAxisAlignment: MediaQuery.sizeOf(context).width < 640
          ? CrossAxisAlignment.start
          : CrossAxisAlignment.end,
      children: [
        Wrap(
          spacing: 15,
          runSpacing: 4,
          children: [
            StatusLabel(
              label: !live
                  ? 'Broker: —'
                  : broker
                  ? 'Broker terhubung'
                  : 'Broker terputus',
              warning: !broker,
            ),
            if (waiting)
              const Text('Menunggu data perangkat', style: caption)
            else
              StatusLabel(
                label: online
                    ? 'ESP32 online'
                    : broker
                    ? 'Perangkat offline'
                    : 'ESP32: —',
                warning: !online,
              ),
          ],
        ),
        if (state.receivedAt != null)
          Text(
            '${online ? 'Diperbarui' : 'Data terakhir'} · ${localStamp(state.receivedAt)}'
            '${!online && age != null && age > 0 ? ' · ≥ $age dtk' : ''}',
            style: caption.copyWith(
              fontSize: 12,
              color: online ? mutedInk : danger,
            ),
          ),
        if (broker && state.json['status'] != 'offline' && state.config == null)
          const Text('Menunggu pengaturan perangkat', style: caption),
      ],
    );
  }
}

class AlarmLine extends StatelessWidget {
  const AlarmLine({
    super.key,
    required this.state,
    required this.live,
    required this.risk,
  });
  final MonitorState state;
  final bool live;
  final Hazards risk;
  @override
  Widget build(BuildContext context) {
    final alarm = state.sample?['alarm'] as int?;
    final online = live && state.online;
    if (alarm == null || (alarm == 0 && online && !risk.active)) {
      return const SizedBox.shrink();
    }
    final (title, note) = switch (alarm) {
      1 => (
        'PZEM tidak terbaca',
        'Proteksi daya tidak tersedia. Periksa sensor sebelum memasang beban.',
      ),
      2 => ('Sensor suhu bermasalah', 'Periksa sensor dan kabel pada colokan.'),
      3 => ('Beban berlebih', 'Kurangi beban. Cek keluaran relay di Colokan.'),
      4 => ('Suhu tinggi', risk.heat),
      _ => ('Normal', ''),
    };
    final color = !online || (risk.hot == 0 && risk.level < 2) ? amber : danger;
    final extra = [
      if (risk.hot != 0 && alarm != 4) risk.heat,
      if (risk.level > 0 && alarm != 3) risk.power,
    ];
    return Semantics(
      liveRegion: true,
      child: Container(
        margin: const EdgeInsets.only(bottom: 16),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: color.withValues(alpha: .1),
          borderRadius: corners,
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(
              online ? Icons.warning_amber_rounded : Icons.cloud_off_outlined,
              color: color,
              size: 21,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    online
                        ? alarm == 0
                              ? risk.title
                              : 'Alarm [$alarm] $title'
                        : alarm == 0
                        ? 'Data terakhir'
                        : 'Data terakhir · Alarm [$alarm] $title',
                    style: heading.copyWith(color: color, fontSize: 15),
                  ),
                  Text(
                    online ? [if (note.isNotEmpty) note, ...extra].join(' ') : 'Pembacaan sudah tidak terkini. Kontrol dinonaktifkan.',
                    style: caption,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class Dashboard extends StatelessWidget {
  const Dashboard({
    super.key,
    required this.state,
    required this.live,
    required this.select,
  });
  final MonitorState state;
  final bool live;
  final ValueChanged<int> select;

  @override
  Widget build(BuildContext context) {
    final data = state.sample;
    final on = live && state.online;
    final relay = data?['relay'] as List?;
    final count = relay?.where((v) => v == 1).length;
    final power = _Power(state: state, online: on);
    final costs = CostPreview(state: state, online: on, open: () => select(3));
    final readings = Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text('Pengukuran', style: heading),
          const SizedBox(height: 17),
          CardGrid(
            minWidth: 118,
            gap: 18,
            children: [
              _Metric(Icons.bolt_rounded, 'Tegangan', reading(data?['v'], 'V')),
              _Metric(
                Icons.electrical_services_rounded,
                'Arus',
                reading(data?['i'], 'A', 3),
              ),
              _Metric(
                Icons.graphic_eq_rounded,
                'Frekuensi',
                reading(data?['f'], 'Hz'),
              ),
              _Metric(
                Icons.speed_rounded,
                'Faktor daya',
                reading(data?['pf'], '', 2),
              ),
              _Metric(
                Icons.thermostat_rounded,
                'Suhu tertinggi',
                reading(data?['suhu'], '°C'),
                color: temperatureColor(data?['suhu'], state),
              ),
              _Metric(
                Icons.wifi_rounded,
                'Sinyal Wi-Fi',
                reading(data?['rssi'], 'dBm', 0),
              ),
            ],
          ),
        ],
      ),
    );
    final energy = Panel(
      padding: const EdgeInsets.fromLTRB(18, 10, 18, 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Expanded(child: Text('Energi · WIB', style: heading)),
              _Link('Lihat riwayat', () => select(2)),
            ],
          ),
          const SizedBox(height: 6),
          LayoutBuilder(
            builder: (context, box) {
              final rows =
                  box.maxWidth < 430 ||
                  MediaQuery.textScalerOf(context).scale(15) > 18;
              final entries = [
                for (final (label, key) in [
                  ('Hari ini', 'kwh_hari'),
                  ('Bulan ini', 'kwh_bulan'),
                  ('Kumulatif PZEM', 'e'),
                ])
                  if (rows)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 5),
                      child: Row(
                        children: [
                          Expanded(child: Text(label, style: caption)),
                          Flexible(
                            child: Text(
                              reading(data?[key], 'kWh', 3),
                              textAlign: TextAlign.end,
                              style: heading.copyWith(
                                fontSize: 16,
                                color: key == 'kwh_hari' ? amber : ink,
                              ),
                            ),
                          ),
                        ],
                      ),
                    )
                  else
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(label, style: caption),
                          const SizedBox(height: 5),
                          Text(
                            reading(data?[key], 'kWh', 3),
                            style: heading.copyWith(
                              color: key == 'kwh_hari' ? amber : ink,
                            ),
                          ),
                        ],
                      ),
                    ),
              ];
              return rows
                  ? Column(children: entries)
                  : Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: entries,
                    );
            },
          ),
        ],
      ),
    );
    final outlets = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionTitle(
          count == null ? 'Colokan' : 'Colokan · $count/4 relay ON',
          trailing: _Link('Kelola', () => select(1)),
        ),
        CardGrid(
          minWidth: 128,
          gap: 12,
          children: [
            for (int i = 0; i < 4; i++)
              _OutletSummary(number: i + 1, state: state, online: on),
          ],
        ),
      ],
    );
    return LayoutBuilder(
      builder: (context, box) {
        if (box.maxWidth < 880) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              power,
              outlets,
              const SizedBox(height: 20),
              energy,
              costs,
              const SizedBox(height: 16),
              readings,
            ],
          );
        }
        return Column(
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(flex: 9, child: power),
                const SizedBox(width: 18),
                Expanded(
                  flex: 12,
                  child: Column(
                    children: [readings, const SizedBox(height: 16), energy],
                  ),
                ),
              ],
            ),
            outlets,
            costs,
          ],
        );
      },
    );
  }
}

class _Link extends StatelessWidget {
  const _Link(this.text, this.tap);
  final String text;
  final VoidCallback tap;
  @override
  Widget build(BuildContext context) => TextButton(
    onPressed: tap,
    style: TextButton.styleFrom(padding: const EdgeInsets.only(left: 6)),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          text,
          style: caption.copyWith(color: amber, fontWeight: FontWeight.w700),
        ),
        const Icon(Icons.chevron_right_rounded, size: 18),
      ],
    ),
  );
}

class _Metric extends StatelessWidget {
  const _Metric(this.icon, this.title, this.value, {this.color = ink});
  final IconData icon;
  final String title, value;
  final Color color;
  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      IconLabel(icon: icon, label: title, color: mutedInk),
      const SizedBox(height: 6),
      FittedBox(
        fit: BoxFit.scaleDown,
        child: Text(value, style: numberStyle.copyWith(color: color)),
      ),
    ],
  );
}

class _Power extends StatelessWidget {
  const _Power({required this.state, required this.online});
  final MonitorState state;
  final bool online;
  @override
  Widget build(BuildContext context) {
    final watts = state.sample?['p'] as num?;
    final limit = state.reported('batas');
    final ratio = watts == null || limit == null ? null : watts / limit;
    final color = !online || ratio == null
        ? mutedInk
        : ratio > 1
        ? danger
        : amber;
    return Panel(
      child: Column(
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            spacing: 14,
            runSpacing: 6,
            children: [
              const Text('Daya aktif total', style: heading),
              if (online &&
                  state.sample?['alarm'] == 0 &&
                  !Hazards.from(state).active)
                const IconLabel(
                  icon: Icons.shield_outlined,
                  label: 'Alarm [0] Normal',
                  color: success,
                ),
            ],
          ),
          const SizedBox(height: 10),
          ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: MediaQuery.sizeOf(context).width < 640 ? 280 : 336,
            ),
            child: AspectRatio(
              aspectRatio: 1.39,
              child: CustomPaint(
                painter: _Dial(ratio, color),
                child: Center(
                  child: FractionallySizedBox(
                    widthFactor: .67,
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const SizedBox(height: 34),
                          Icon(Icons.bolt_rounded, size: 33, color: color),
                          Text(
                            reading(watts, 'W'),
                            style: numberStyle.copyWith(
                              fontSize: 46,
                              letterSpacing: -2,
                              color: online && watts != null ? ink : mutedInk,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            ratio == null
                                ? 'Belum terukur'
                                : '${(ratio * 100).round()}% dari batas',
                            style: bodyStyle.copyWith(color: color),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
          const Divider(height: 22),
          Row(
            children: [
              const Expanded(child: Text('Batas daya', style: caption)),
              Text(reading(limit, 'W', 0), style: heading),
            ],
          ),
        ],
      ),
    );
  }
}

class _Dial extends CustomPainter {
  const _Dial(this.ratio, this.color);
  final double? ratio;
  final Color color;
  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height * .63);
    final radius = size.width * .405;
    final rect = Rect.fromCircle(center: center, radius: radius);
    const start = math.pi * .82, span = math.pi * 1.36;
    final amount = (ratio ?? 0).clamp(0.0, 1.0);
    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = radius * .088
      ..strokeCap = StrokeCap.round
      ..color = border;
    canvas.drawArc(rect, start, span, false, stroke);
    if (amount > 0) {
      stroke.color = color;
      canvas.drawArc(rect, start, span * amount, false, stroke);
    }
    final tick = Paint()..strokeWidth = 1.6;
    for (int i = 0; i <= 60; i++) {
      final angle = start + span * i / 60;
      final direction = Offset(math.cos(angle), math.sin(angle));
      tick.color = amount > 0 && i / 60 <= amount
          ? color
          : i % 5 == 0
          ? mutedInk
          : border;
      canvas.drawLine(
        center + direction * (radius * 1.10),
        center + direction * (radius * (i % 5 == 0 ? 1.17 : 1.135)),
        tick,
      );
    }
    if (ratio != null) {
      final angle = start + span * amount;
      final point = center + Offset(math.cos(angle), math.sin(angle)) * radius;
      canvas.drawCircle(point, radius * .066, Paint()..color = color);
      canvas.drawCircle(point, radius * .029, Paint()..color = night);
    }
  }

  @override
  bool shouldRepaint(_Dial old) => old.ratio != ratio || old.color != color;
}

Color temperatureColor(num? t, MonitorState state, [int? index]) {
  final trip = state.reported('trip');
  if (t == null) return mutedInk;
  return trip != null && t >= trip
      ? danger
      : index == null
      ? cool
      : probes[index];
}

class _OutletSummary extends StatelessWidget {
  const _OutletSummary({
    required this.state,
    required this.number,
    required this.online,
  });
  final MonitorState state;
  final int number;
  final bool online;
  @override
  Widget build(BuildContext context) {
    final i = number - 1;
    final t = state.sample?['t'][i] as num?;
    final relay = state.sample?['relay'][i] as int?;
    final color = online && relay == 1 ? amber : mutedInk;
    final trip = state.reported('trip');
    final temperature = online ? temperatureColor(t, state, i) : mutedInk;
    return Panel(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.outlet_outlined, color: color, size: 25),
              const Spacer(),
              Text(
                switchText(relay),
                style: caption.copyWith(
                  color: color,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
          const SizedBox(height: 9),
          Text('Colokan $number', style: heading.copyWith(fontSize: 16)),
          const SizedBox(height: 3),
          Text(reading(t, '°C'), style: bodyStyle.copyWith(color: temperature)),
          if (online && trip != null && trip > 0 && t != null && t >= 0) ...[
            const SizedBox(height: 10),
            Semantics(
              label: '${reading(t, '°C')} dari batas $trip °C',
              child: ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: LinearProgressIndicator(
                  value: (t / trip).clamp(0.0, 1.0),
                  color: temperature,
                  backgroundColor: raised,
                  minHeight: 5,
                ),
              ),
            ),
          ] else
            const SizedBox(height: 15),
        ],
      ),
    );
  }
}

class EventRow extends StatelessWidget {
  const EventRow(this.event, {super.key});
  final Json event;
  static final _details = RegExp(
    r'^(?:Beban (?:\d+ W melebihi batas \d+ W|melebihi batas)\. Colokan [1-4] diputus\.'
    r'|Suhu colokan [1-4] \d+\.\d C \(batas \d+\)\. Colokan diputus\.'
    r'|Sensor suhu [1-4] tidak terbaca\. Periksa kabel\.'
    r'|PZEM tidak terbaca\. Proteksi daya tidak aktif\.)$',
  );
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 12),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Icon(Icons.warning_amber_rounded, size: 21, color: danger),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                spacing: 8,
                runSpacing: 3,
                children: [
                  Text(
                    eventName(event['kode']),
                    style: heading.copyWith(fontSize: 16),
                  ),
                  Text(localStamp(DateTime.parse(event['at'])), style: caption),
                ],
              ),
              if (_details.hasMatch(event['teks']))
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(event['teks'], style: caption),
                ),
            ],
          ),
        ),
      ],
    ),
  );
}

const priorityRule =
    'Saat beban berlebih, colokan dengan angka prioritas terbesar diputus lebih dulu.';

class Outlets extends StatelessWidget {
  const Outlets({
    super.key,
    required this.api,
    required this.live,
    required this.state,
    required this.enabled,
    required this.sending,
    required this.send,
  });
  final MonitorApi api;
  final bool live, enabled;
  final MonitorState state;
  final Set<String> sending;
  final SendCommand send;
  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      const Text('Suhu dan aktivitas · 1 jam terakhir', style: heading),
      const SizedBox(height: 5),
      const Text(
        'Saklar adalah izin pengguna. Relay menunjukkan keluaran ESP32.',
        style: caption,
      ),
      const SizedBox(height: 16),
      OutletHistory(api: api, state: state, live: live, outlet: _outlet),
      const SizedBox(height: 16),
      const Text(
        '$priorityRule Durasi ON hanya mencakup sampel berurutan tanpa jeda data.',
        style: caption,
      ),
    ],
  );
  Widget _outlet(int n, Widget history) {
    final target = 'saklar/$n';
    final reported = state.reported(target);
    final relay = state.sample?['relay'][n - 1] as int?;
    final t = state.sample?['t'][n - 1] as num?;
    final online = live && state.online;
    final editable =
        enabled && !state.pending(target) && !sending.contains(target);
    final color = online && relay == 1 ? amber : mutedInk;
    return Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(Icons.outlet_outlined, color: color, size: 29),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Colokan $n', style: heading),
                    Text(
                      'Prioritas ${state.reported('prio/$n') ?? '—'}',
                      style: caption,
                    ),
                  ],
                ),
              ),
              Expanded(
                child: FittedBox(
                  alignment: Alignment.centerRight,
                  fit: BoxFit.scaleDown,
                  child: Text(
                    reading(t, '°C'),
                    style: numberStyle.copyWith(
                      color: online
                          ? temperatureColor(t, state, n - 1)
                          : mutedInk,
                    ),
                  ),
                ),
              ),
            ],
          ),
          CommandNote(state.command('prio/$n')),
          const SizedBox(height: 16),
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            spacing: 8,
            runSpacing: 4,
            children: [
              Text('Saklar terlapor: ${switchText(reported)}', style: caption),
              Text(
                'Relay terlapor: ${switchText(relay)}',
                style: caption.copyWith(
                  color: color,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
          const SizedBox(height: 9),
          Row(
            children: [
              for (final value in [1, 0]) ...[
                if (value == 0) const SizedBox(width: 8),
                Expanded(
                  child: _SwitchChoice(
                    n: n,
                    value: value,
                    selected: reported == value,
                    online: online,
                    press: editable && reported != value
                        ? () => send(target, value)
                        : null,
                  ),
                ),
              ],
            ],
          ),
          CommandNote(state.command(target)),
          const Divider(height: 30),
          history,
        ],
      ),
    );
  }
}

class _SwitchChoice extends StatelessWidget {
  const _SwitchChoice({
    required this.n,
    required this.value,
    required this.selected,
    required this.online,
    required this.press,
  });
  final int n, value;
  final bool selected, online;
  final VoidCallback? press;
  @override
  Widget build(BuildContext context) {
    final active = selected && online && value == 1;
    return Semantics(
      selected: selected,
      child: FilledButton(
        onPressed: press,
        style: FilledButton.styleFrom(
          backgroundColor: night,
          foregroundColor: ink,
          disabledBackgroundColor: active
              ? amber
              : selected
              ? raised
              : night,
          disabledForegroundColor: active
              ? night
              : selected
              ? ink
              : mutedInk,
        ),
        child: Text(
          switchText(value),
          semanticsLabel: 'Saklar $n ${switchText(value)}',
        ),
      ),
    );
  }
}

class CommandNote extends StatelessWidget {
  const CommandNote(this.command, {super.key});
  final Json? command;
  @override
  Widget build(BuildContext context) {
    final text = switch (command?['status']) {
      'pending' => 'Menunggu konfirmasi',
      'timeout' => 'Waktu konfirmasi habis',
      'interrupted' => 'Koneksi terputus. Periksa nilai terlapor.',
      _ => null,
    };
    if (text == null) return const SizedBox.shrink();
    return Semantics(
      liveRegion: true,
      child: Padding(
        padding: const EdgeInsets.only(top: 6),
        child: Text(
          text,
          style: caption.copyWith(
            color: command?['status'] == 'pending' ? amber : danger,
          ),
        ),
      ),
    );
  }
}
