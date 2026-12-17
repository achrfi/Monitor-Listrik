import 'package:material_ui/material_ui.dart';

import 'api.dart';
import 'design.dart';

class ConnectionLine extends StatelessWidget {
  const ConnectionLine({super.key, required this.state, required this.live});
  final MonitorState state;
  final bool live;

  @override
  Widget build(BuildContext context) {
    final online = live && state.online;
    final broker = live && state.broker;
    final age = state.json['age_seconds'] as int?;
    final ageText = online
        ? 'Umur < 6 dtk'
        : age != null && age > 0
        ? 'Umur ≥ $age dtk'
        : null;
    final waiting =
        broker && state.json['status'] != 'offline' && state.sample == null;
    return Wrap(
      spacing: 16,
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
        if (state.receivedAt != null)
          Text(
            '${online ? 'Diperbarui' : 'Data terakhir'} · ${localStamp(state.receivedAt)}'
            '${ageText == null ? '' : ' · $ageText'}',
            style: caption,
          ),
        if (broker && state.json['status'] != 'offline' && state.config == null)
          const Text('Menunggu pengaturan perangkat', style: caption),
      ],
    );
  }
}

String reading(Object? value, String unit, [int digits = 1]) =>
    '${readNumber(value, digits)}${unit.isEmpty ? '' : ' $unit'}';

class Dashboard extends StatelessWidget {
  const Dashboard({super.key, required this.state});
  final MonitorState state;

  @override
  Widget build(BuildContext context) {
    final data = state.sample;
    final power = data?['p'] as num?;
    final limit = state.reported('batas');
    final ratio = power == null || limit == null ? null : power / limit;
    final alarm = data?['alarm'] as int?;
    final alarmText = switch (alarm) {
      0 => 'Normal',
      1 => 'PZEM tidak terbaca',
      2 => 'Sensor suhu bermasalah',
      3 => 'Beban berlebih',
      4 => 'Suhu tinggi',
      _ => 'Menunggu data perangkat',
    };
    final metrics = {
      'Tegangan': reading(data?['v'], 'V'),
      'Arus': reading(data?['i'], 'A', 3),
      'Frekuensi': reading(data?['f'], 'Hz'),
      'Faktor daya': reading(data?['pf'], '', 2),
      'Suhu tertinggi': reading(data?['suhu'], '°C'),
      'RSSI': reading(data?['rssi'], 'dBm', 0),
    };
    final energy = {
      'Kumulatif PZEM': reading(data?['e'], 'kWh', 3),
      'Hari ini': reading(data?['kwh_hari'], 'kWh', 3),
      'Bulan ini': reading(data?['kwh_bulan'], 'kWh', 3),
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: EdgeInsets.all(
            MediaQuery.sizeOf(context).width < 640 ? 16 : 32,
          ),
          color: ink,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                spacing: 12,
                runSpacing: 4,
                children: [
                  const Text(
                    '> Daya aktif total',
                    style: TextStyle(color: paper),
                  ),
                  Text(
                    alarm == null ? alarmText : 'Alarm [$alarm] $alarmText',
                    style: TextStyle(
                      color: alarm == null
                          ? ash
                          : alarm == 0
                          ? success
                          : warning,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                reading(power, 'W'),
                style: heading.copyWith(color: paper, fontSize: 38),
              ),
              if (ratio != null) ...[
                const SizedBox(height: 12),
                Semantics(
                  label: 'Pemakaian terhadap batas daya',
                  value: '${(100 * ratio).round()}%',
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      final cells = (constraints.maxWidth / 12).floor();
                      final active = (ratio * cells).round();
                      return Row(
                        children: [
                          for (var i = 0; i < cells; i++)
                            Expanded(
                              child: Container(
                                height: 14,
                                margin: const EdgeInsets.only(right: 3),
                                color: i >= active
                                    ? bodyInk
                                    : ratio > 1
                                    ? warning
                                    : success,
                              ),
                            ),
                        ],
                      );
                    },
                  ),
                ),
              ],
              const SizedBox(height: 12),
              Text(
                'Batas daya: ${reading(limit, 'W', 0)}',
                style: caption.copyWith(color: ash),
              ),
            ],
          ),
        ),
        const SectionTitle('Pengukuran'),
        _Readings(metrics),
        const SectionTitle('Energi total · WIB'),
        _Readings(energy),
        if (state.event case final event?) ...[
          const SectionTitle('Kejadian terakhir'),
          EventRow(event),
        ],
      ],
    );
  }
}

class EventRow extends StatelessWidget {
  const EventRow(this.event, {super.key});
  final Json event;

  // Only render the firmware's known messages, never arbitrary broker text.
  static final _details = RegExp(
    r'^(?:Beban (?:\d+ W melebihi batas \d+ W|melebihi batas)\. Colokan [1-4] diputus\.'
    r'|Suhu colokan [1-4] \d+\.\d C \(batas \d+\)\. Colokan diputus\.'
    r'|Sensor suhu [1-4] tidak terbaca\. Periksa kabel\.'
    r'|PZEM tidak terbaca\. Proteksi daya tidak aktif\.)$',
  );

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 8),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('[!] ${eventName(event['kode'])}', style: heading),
        if (_details.hasMatch(event['teks'])) Text(event['teks']),
        Text(localStamp(DateTime.parse(event['at'])), style: caption),
      ],
    ),
  );
}

class _Readings extends StatelessWidget {
  const _Readings(this.values);
  final Map<String, String> values;

  @override
  Widget build(BuildContext context) => Panel(
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
    child: LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= 640;
        return Wrap(
          children: [
            for (final item in values.entries)
              SizedBox(
                width: wide ? constraints.maxWidth / 3 : constraints.maxWidth,
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: wide
                      ? Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(item.key, style: caption),
                            Text(item.value, style: heading),
                          ],
                        )
                      : Row(
                          children: [
                            Expanded(child: Text(item.key, style: caption)),
                            Expanded(
                              child: Text(
                                item.value,
                                style: heading,
                                textAlign: TextAlign.right,
                              ),
                            ),
                          ],
                        ),
                ),
              ),
          ],
        );
      },
    ),
  );
}

class Outlets extends StatelessWidget {
  const Outlets({
    super.key,
    required this.state,
    required this.enabled,
    required this.sending,
    required this.send,
  });
  final MonitorState state;
  final bool enabled;
  final Set<String> sending;
  final SendCommand send;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      const PageTitle('Colokan'),
      const Text(
        'Saklar menunjukkan izin dari pengguna. Relay menunjukkan keluaran ESP32.',
        style: caption,
      ),
      const SizedBox(height: 16),
      CardGrid(children: [for (var n = 1; n <= 4; n++) _outlet(n)]),
    ],
  );

  Widget _outlet(int n) {
    final target = 'saklar/$n';
    final reported = state.reported(target);
    final relay = state.sample?['relay'][n - 1] as int?;
    final temperature = state.sample?['t'][n - 1];
    final editable =
        enabled && !state.pending(target) && !sending.contains(target);
    return Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            children: [
              Text('Colokan $n', style: heading),
              Text(reading(temperature, '°C'), style: heading),
            ],
          ),
          Text(
            'Prioritas: ${state.reported('prio/$n') ?? '—'}',
            style: caption,
          ),
          CommandNote(state.command('prio/$n')),
          const SizedBox(height: 12),
          Text('Saklar terlapor: ${switchText(reported)}'),
          Text('Relay terlapor:  ${switchText(relay)}', style: heading),
          const SizedBox(height: 12),
          Row(
            children: [
              for (final value in [1, 0]) ...[
                if (value == 0) const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton(
                    onPressed: editable && reported != value
                        ? () => send(target, value)
                        : null,
                    child: Text(
                      switchText(value),
                      semanticsLabel: 'Saklar $n ${switchText(value)}',
                    ),
                  ),
                ),
              ],
            ],
          ),
          CommandNote(state.command(target), binary: true),
        ],
      ),
    );
  }
}

class CommandNote extends StatelessWidget {
  const CommandNote(this.command, {super.key, this.binary = false});
  final Json? command;
  final bool binary;

  @override
  Widget build(BuildContext context) {
    if (command == null) return const SizedBox.shrink();
    final value = binary ? switchText(command!['value']) : command!['value'];
    final text = switch (command!['status']) {
      'pending' => 'Menunggu konfirmasi',
      'timeout' => 'Waktu konfirmasi habis',
      'interrupted' => 'Koneksi terputus, belum terkonfirmasi',
      _ => 'Terkonfirmasi',
    };
    return Semantics(
      liveRegion: true,
      child: Text(
        'Permintaan $value · $text',
        style: caption.copyWith(
          color: ['timeout', 'interrupted'].contains(command!['status'])
              ? danger
              : mutedInk,
        ),
      ),
    );
  }
}
