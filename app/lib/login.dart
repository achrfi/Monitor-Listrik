import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import 'design.dart';

void showGuide(BuildContext context) => showDialog<void>(
  context: context,
  builder: (context) => AlertDialog(
    scrollable: true,
    title: const Text('Panduan koneksi', style: heading),
    content: const Text(
      '[1] Hubungkan perangkat ke Wi-Fi yang sama dengan laptop.\n\n'
      '[2] Jalankan Mulai-Monitor.ps1 di laptop. Biarkan terminal terbuka.\n\n'
      '[3] Salin token operator dari terminal, lalu tekan Hubungkan. '
      'Di Android, isi juga alamat server laptop beserta port.',
      style: bodyStyle,
    ),
    actions: [
      FilledButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Tutup'),
      ),
    ],
  ),
);

class Login extends StatefulWidget {
  const Login({
    super.key,
    required this.address,
    required this.token,
    required this.connect,
    required this.connecting,
    required this.error,
  });

  final TextEditingController address;
  final TextEditingController token;
  final VoidCallback connect;
  final bool connecting;
  final String? error;

  @override
  State<Login> createState() => _LoginState();
}

class _LoginState extends State<Login> {
  bool _hidden = true;

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= 850;
    const intro = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        PageTitle('Akses operator'),
        SizedBox(height: 8),
        Text('Masuk untuk memantau daya listrik dan mengatur empat colokan.'),
      ],
    );
    final form = AutofillGroup(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (!kIsWeb) ...[
            TextField(
              controller: widget.address,
              enabled: !widget.connecting,
              keyboardType: TextInputType.url,
              textInputAction: TextInputAction.next,
              autocorrect: false,
              decoration: const InputDecoration(
                labelText: 'Alamat server (IP laptop)',
              ),
            ),
            const SizedBox(height: 16),
          ],
          const Text('Token operator', style: heading),
          const SizedBox(height: 8),
          Semantics(
            label: 'Token operator',
            child: TextField(
              controller: widget.token,
              enabled: !widget.connecting,
              obscureText: _hidden,
              autocorrect: false,
              enableSuggestions: false,
              onSubmitted: (_) => widget.connect(),
              decoration: InputDecoration(
                hintText: 'Masukkan token',
                suffixIcon: TextButton(
                  onPressed: widget.connecting
                      ? null
                      : () => setState(() => _hidden = !_hidden),
                  child: Text(
                    _hidden ? '[lihat]' : '[tutup]',
                    semanticsLabel: _hidden
                        ? 'Tampilkan token'
                        : 'Sembunyikan token',
                    style: caption.copyWith(color: ink),
                  ),
                ),
              ),
            ),
          ),
          if (widget.error != null)
            Semantics(
              liveRegion: true,
              child: Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  widget.error!,
                  style: caption.copyWith(color: danger),
                ),
              ),
            ),
          const SizedBox(height: 16),
          FilledButton(
            onPressed: widget.connecting ? null : widget.connect,
            child: Text(widget.connecting ? 'Menghubungkan…' : 'Hubungkan →'),
          ),
        ],
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Terminal(connecting: widget.connecting),
        SizedBox(height: wide ? 56 : 32),
        if (wide)
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Expanded(child: intro),
              const SizedBox(width: 96),
              Expanded(child: form),
            ],
          )
        else ...[
          intro,
          const SizedBox(height: 24),
          form,
        ],
        SizedBox(height: wide ? 64 : 40),
        const Divider(height: 1, color: border),
        const SizedBox(height: 16),
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          spacing: 16,
          runSpacing: 8,
          children: [
            const Text('MQTT  /  SSE', style: caption),
            const Text('ESP32  /  PZEM-004T  /  DS18B20', style: caption),
          ],
        ),
      ],
    );
  }
}

class _Terminal extends StatelessWidget {
  const _Terminal({required this.connecting});
  final bool connecting;

  @override
  Widget build(BuildContext context) {
    final compact = MediaQuery.sizeOf(context).width < 640;
    return ColoredBox(
      color: ink,
      child: Padding(
        padding: EdgeInsets.symmetric(vertical: compact ? 40 : 64),
        child: Column(
          children: [
            SizedBox(
              width: double.infinity,
              height: compact ? 48 : 80,
              child: const CustomPaint(painter: _Wordmark()),
            ),
            const SizedBox(height: 24),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: const BoxDecoration(
                color: charcoal,
                borderRadius: corners,
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text(
                    '> ',
                    style: TextStyle(
                      color: success,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  Flexible(
                    child: Text(
                      connecting
                          ? 'Menghubungkan ke server'
                          : 'Menunggu token operator',
                      style: caption.copyWith(color: paper),
                    ),
                  ),
                  const SizedBox(width: 8),
                  const ColoredBox(
                    color: ash,
                    child: SizedBox(width: 8, height: 16),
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

// Five-column pixel glyphs. A zero bit leaves a terminal cell blank.
class _Wordmark extends CustomPainter {
  const _Wordmark();
  static const glyphs = {
    'm': [0, 0, 31, 31, 21, 21, 21],
    'o': [0, 0, 31, 27, 27, 27, 31],
    'n': [0, 0, 31, 27, 27, 27, 27],
    'i': [3, 0, 3, 3, 3, 3, 3],
    't': [0, 24, 31, 24, 24, 24, 31],
    'r': [0, 0, 31, 24, 24, 24, 24],
    'l': [3, 3, 3, 3, 3, 3, 3],
    's': [0, 0, 31, 24, 31, 3, 31],
    'k': [24, 24, 27, 30, 28, 30, 27],
  };

  @override
  void paint(Canvas canvas, Size size) {
    const name = 'monitorlistrik';
    final cell = math.min(
      size.height / 8,
      size.width / (size.width < 600 ? 80 : 110),
    );
    final paint = Paint()..isAntiAlias = false;
    var x = (size.width - 71 * cell) / 2;
    final top = (size.height - 7 * cell) / 2;
    // The two sine traces form the edges of the brand, not a data plot.
    paint.color = mutedInk;
    for (var i = 0; size.width >= 600 && i < x - cell * 3; i += 6) {
      final y = size.height * (.5 + .34 * math.sin(i / 22));
      canvas.drawRect(Rect.fromLTWH(i.toDouble(), y, 3, 3), paint);
      canvas.drawRect(
        Rect.fromLTWH(size.width - i - 3, size.height - y, 3, 3),
        paint,
      );
    }
    for (var i = 0; i < name.length; i++) {
      final rows = glyphs[name[i]]!;
      final width = name[i] == 'i' || name[i] == 'l' ? 2 : 5;
      for (var y = 0; y < rows.length; y++) {
        for (var col = 0; col < width; col++) {
          if (rows[y] & (1 << col) == 0) continue;
          paint.color = i < 7 ? ash : paper;
          canvas.drawRect(
            Rect.fromLTWH(
              x + (width - col - 1) * cell,
              top + y * cell,
              cell,
              cell,
            ),
            paint,
          );
        }
      }
      x += (width + 1) * cell;
    }
  }

  @override
  bool shouldRepaint(_Wordmark oldDelegate) => false;
}
