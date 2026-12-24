import 'package:material_ui/material_ui.dart';

import 'api.dart';
import 'dashboard.dart';
import 'design.dart';
import 'wifi_form.dart';

class SettingsForm extends StatelessWidget {
  const SettingsForm({
    super.key,
    required this.api,
    required this.state,
    required this.live,
    required this.enabled,
    required this.sending,
    required this.send,
  });
  final MonitorApi api;
  final MonitorState state;
  final bool live;
  final bool enabled;
  final Set<String> sending;
  final SendCommand send;

  bool editable(String key) =>
      enabled && !state.pending(key) && !sending.contains(key);

  @override
  Widget build(BuildContext context) {
    final mute = state.reported('mute');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const IconLabel(icon: Icons.shield_outlined, label: 'Batas proteksi'),
        const SizedBox(height: 12),
        CardGrid(
          minWidth: 288,
          children: [
            for (final (key, label, min, max) in [
              ('batas', 'Daya (W)', 50, 2000),
              ('trip', 'Suhu (°C)', 40, 80),
            ])
              _Limit(
                label: label,
                min: min,
                max: max,
                value: state.reported(key),
                enabled: editable(key),
                command: state.command(key),
                send: (value) => send(key, value),
              ),
          ],
        ),
        const SectionTitle(
          'Prioritas colokan',
          icon: Icons.low_priority_rounded,
        ),
        Panel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                '$priorityRule Angka 1 paling dipertahankan. Pilihan langsung dikirim.',
                style: caption,
              ),
              const SizedBox(height: 16),
              CardGrid(
                minWidth: 112,
                gap: 12,
                children: [for (var n = 1; n <= 4; n++) _priority(n)],
              ),
            ],
          ),
        ),
        CardGrid(
          minWidth: 350,
          gap: 10,
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const SectionTitle(
                  'Buzzer',
                  icon: Icons.notifications_outlined,
                ),
                Panel(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      ToggleRow(
                        'Bisukan buzzer: ${switchText(mute)}',
                        value: mute == 1,
                        onChanged: editable('mute')
                            ? (v) => send('mute', v ? 1 : 0)
                            : null,
                      ),
                      CommandNote(state.command('mute')),
                      const SizedBox(height: 6),
                      const Text(
                        'Alarm suhu tinggi tetap berbunyi. Status bisu dapat berubah saat ESP32 menyala ulang.',
                        style: caption,
                      ),
                    ],
                  ),
                ),
              ],
            ),
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const SectionTitle('Wi-Fi ESP32', icon: Icons.wifi_rounded),
                _WifiSettings(
                  api: api,
                  state: state,
                  live: live,
                  enabled: enabled && sending.isEmpty,
                  send: send,
                ),
              ],
            ),
          ],
        ),
      ],
    );
  }

  Widget _priority(int n) {
    final target = 'prio/$n';
    final value = state.reported(target);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Colokan $n', style: bodyStyle),
        const SizedBox(height: 8),
        InputDecorator(
          decoration: InputDecoration(enabled: editable(target)),
          child: DropdownButtonHideUnderline(
            child: DropdownButton<int>(
              value: value,
              hint: const Text('—'),
              isDense: true,
              isExpanded: true,
              elevation: 0,
              icon: Icon(
                Icons.expand_more_rounded,
                semanticLabel: 'Prioritas colokan $n',
              ),
              style: bodyStyle,
              items: [
                for (var p = 1; p <= 9; p++)
                  DropdownMenuItem(value: p, child: Text('$p')),
              ],
              onChanged: editable(target)
                  ? (v) {
                      if (v != null && v != value) send(target, v);
                    }
                  : null,
            ),
          ),
        ),
        CommandNote(state.command(target)),
      ],
    );
  }
}

class _WifiSettings extends StatelessWidget {
  const _WifiSettings({
    required this.api,
    required this.state,
    required this.live,
    required this.enabled,
    required this.send,
  });

  final MonitorApi api;
  final MonitorState state;
  final bool live;
  final bool enabled;
  final SendCommand send;

  Future<void> _choose(
    BuildContext context,
    int session,
    int slot,
    String ssid,
  ) async {
    final accepted = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        scrollable: true,
        title: const Text('Ganti Wi-Fi ESP32?', style: heading),
        content: Text(
          'Pindah ke “$ssid”? Data akan terputus sementara. '
          'Segera hubungkan laptop dan HP ke jaringan tujuan. '
          'Jika IP laptop berubah, buka alamat dashboard yang baru.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: const Text('Batal'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: const Text('Pindahkan ESP32'),
          ),
        ],
      ),
    );
    if (accepted == true && context.mounted) {
      await send('wifi', slot, wifiSession: session);
    }
  }

  @override
  Widget build(BuildContext context) {
    final wifi = state.config?['wifi'] as Json?;
    final names = (wifi?['ssids'] as List?)?.cast<String>() ?? const <String>[];
    final current = wifi?['current'] as int?;
    final change = state.command('wifi');
    final addition = state.command('wifi_add');
    final busy = state.pending('wifi');
    final canSwitch =
        enabled &&
        !(state.json['commands'] as Json).values.any(
          (cmd) => cmd['status'] == 'pending',
        );
    return Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (busy)
            Text(
              'Menunggu ESP32 tersambung ke “${change!['ssid']}”…',
              style: heading,
            )
          else if (wifi == null)
            Text(
              live && state.online
                  ? 'Daftar jaringan belum tersedia dari ESP32.'
                  : 'Menunggu ESP32 online.',
            )
          else
            Text(
              '${live && state.online ? 'Wi-Fi aktif' : 'Wi-Fi terakhir'}: ${names[current! - 1]}',
              style: heading,
            ),
          if (change?['status'] == 'timeout')
            const StatusLabel(
              label:
                  'Pindah Wi-Fi belum terverifikasi. Periksa jaringan aktif.',
              warning: true,
            ),
          if (change?['status'] == 'fallback')
            const StatusLabel(
              label: 'ESP32 tersambung kembali lewat jaringan lain.',
              warning: true,
            ),
          const SizedBox(height: 8),
          if (wifi != null && !busy) ...[
            Text(
              'Jaringan 2,4 GHz · ${names.length}/8 tersimpan',
              style: caption,
            ),
            const SizedBox(height: 12),
            if (state.pending('wifi_add'))
              const Text('Menunggu ESP32 menyimpan jaringan…', style: heading)
            else if (addition?['status'] == 'timeout' ||
                addition?['status'] == 'interrupted')
              const StatusLabel(
                label: 'Penyimpanan belum terverifikasi. Periksa daftar sebelum mencoba lagi.',
                warning: true,
              ),
            if (names.length >= 8)
              const Text(
                'Daftar penuh. Hapus jaringan lewat USB untuk menambah jaringan lain.',
                style: caption,
              )
            else if (wifi['add'] != true)
              const Text(
                'Perbarui firmware ESP32 untuk menambah jaringan dari aplikasi.',
                style: caption,
              )
            else if (!api.canSendPassword)
              const Text(
                'Untuk menambah jaringan dari HP, buka alamat HTTPS dari terminal laptop. Di laptop, gunakan http://127.0.0.1:8080/.',
                style: caption,
              )
            else if (!state.pending('wifi_add'))
              WifiForm(
                key: ValueKey(wifi['session']),
                api: api,
                session: wifi['session'],
                names: names,
                enabled: canSwitch,
              ),
          ],
          if (!busy && wifi != null)
            for (var i = 0; i < names.length; i++)
              if (i + 1 != current)
                Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: OutlinedButton(
                    onPressed: canSwitch
                        ? () =>
                              _choose(context, wifi['session'], i + 1, names[i])
                        : null,
                    child: Row(
                      children: [
                        const Icon(
                          Icons.wifi_rounded,
                          size: 18,
                          color: mutedInk,
                        ),
                        const SizedBox(width: 10),
                        Expanded(child: Text('Pakai ${names[i]}')),
                        const Icon(
                          Icons.chevron_right_rounded,
                          size: 18,
                          color: mutedInk,
                        ),
                      ],
                    ),
                  ),
                ),
        ],
      ),
    );
  }
}

class _Limit extends StatefulWidget {
  const _Limit({
    required this.label,
    required this.min,
    required this.max,
    required this.value,
    required this.enabled,
    required this.command,
    required this.send,
  });
  final String label;
  final int min, max;
  final int? value;
  final bool enabled;
  final Json? command;
  final ValueChanged<int> send;

  @override
  State<_Limit> createState() => _LimitState();
}

class _LimitState extends State<_Limit> {
  final _input = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  void _submit() {
    if (!widget.enabled) return;
    final value = int.tryParse(_input.text.trim(), radix: 10);
    if (value == null || value < widget.min || value > widget.max) {
      setState(
        () => _error = 'Isi bilangan bulat ${widget.min}–${widget.max}.',
      );
      return;
    }
    setState(() => _error = null);
    widget.send(value);
    _input.clear();
  }

  @override
  Widget build(BuildContext context) => Panel(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          spacing: 8,
          runSpacing: 5,
          children: [
            Text(widget.label, style: heading),
            Text(
              'Terlapor: ${widget.value ?? '—'}',
              style: bodyStyle.copyWith(
                color: widget.label.startsWith('Suhu') ? cool : amber,
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: TextField(
                controller: _input,
                enabled: widget.enabled,
                keyboardType: TextInputType.number,
                onSubmitted: (_) => _submit(),
                decoration: InputDecoration(
                  hintText: '${widget.min}–${widget.max}',
                ),
              ),
            ),
            const SizedBox(width: 8),
            FilledButton(
              onPressed: widget.enabled ? _submit : null,
              child: Text('Kirim', semanticsLabel: 'Kirim ${widget.label}'),
            ),
          ],
        ),
        if (_error != null)
          Text(_error!, style: caption.copyWith(color: danger)),
        CommandNote(widget.command),
      ],
    ),
  );
}
