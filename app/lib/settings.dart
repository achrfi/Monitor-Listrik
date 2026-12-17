import 'package:material_ui/material_ui.dart';

import 'api.dart';
import 'dashboard.dart';
import 'design.dart';

class SettingsForm extends StatelessWidget {
  const SettingsForm({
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

  bool editable(String key) =>
      enabled && !state.pending(key) && !sending.contains(key);

  @override
  Widget build(BuildContext context) {
    final mute = state.reported('mute');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const PageTitle('Pengaturan'),
        const Text(
          'Nilai terlapor berasal dari ESP32. Setiap perubahan perlu konfirmasi perangkat.',
          style: caption,
        ),
        const SectionTitle('Batas proteksi'),
        CardGrid(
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
        const SectionTitle('Prioritas colokan'),
        const Text(
          'Angka lebih besar berarti lebih penting. Pilih angka untuk mengirim perubahan.',
          style: caption,
        ),
        const SizedBox(height: 16),
        CardGrid(
          minWidth: 200,
          children: [for (var n = 1; n <= 4; n++) _priority(n)],
        ),
        const SectionTitle('Buzzer'),
        ToggleRow(
          'Bisukan buzzer: ${switchText(mute)}',
          value: mute == 1,
          onChanged: editable('mute') ? (v) => send('mute', v ? 1 : 0) : null,
        ),
        CommandNote(state.command('mute'), binary: true),
        const SizedBox(height: 8),
        const Text(
          'Alarm suhu tinggi tetap berbunyi. Status bisu dapat berubah saat ESP32 menyala ulang.',
          style: caption,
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
        Text('Colokan $n', style: heading),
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
              icon: const Text('[v]', style: caption),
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
        Text(widget.label, style: heading),
        Text('Terlapor: ${widget.value ?? '—'}', style: caption),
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
