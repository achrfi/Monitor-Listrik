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
      '1. Hubungkan perangkat dan laptop ke Wi-Fi yang sama.\n\n'
      '2. Jalankan Mulai-Privat.cmd di laptop dan biarkan terminal terbuka.\n\n'
      '3. Di Android, isi alamat server dari terminal, termasuk port. '
      'Gunakan HTTPS dari HP untuk menambahkan jaringan.\n\n'
      '4. Masukkan token dari server\\data\\operator.txt dan tekan Hubungkan.',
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
  final TextEditingController address, token;
  final VoidCallback connect;
  final bool connecting;
  final String? error;
  @override
  State<Login> createState() => _LoginState();
}

class _LoginState extends State<Login> {
  bool _hidden = true;
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final wide = box.maxWidth >= 850;
      final form = ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 410),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (wide) ...[
              const IconLabel(
                icon: Icons.lock_outline_rounded,
                label: 'Akses operator',
              ),
              const SizedBox(height: 16),
              const PageTitle('Hubungkan perangkat'),
              const SizedBox(height: 8),
              const Text(
                'Gunakan token operator dari server Monitor Listrik.',
                style: caption,
              ),
              const SizedBox(height: 30),
            ] else ...[
              const IconLabel(
                icon: Icons.lock_outline_rounded,
                label: 'Akses operator',
              ),
              const SizedBox(height: 16),
            ],
            if (!kIsWeb) ...[
              TextField(
                controller: widget.address,
                enabled: !widget.connecting,
                keyboardType: TextInputType.url,
                autocorrect: false,
                textInputAction: TextInputAction.next,
                decoration: const InputDecoration(
                  labelText: 'Alamat server',
                  prefixIcon: Icon(Icons.dns_outlined),
                ),
              ),
              const SizedBox(height: 18),
            ],
            TextField(
              controller: widget.token,
              enabled: !widget.connecting,
              obscureText: _hidden,
              autocorrect: false,
              enableSuggestions: false,
              autofillHints: null,
              enableIMEPersonalizedLearning: false,
              onSubmitted: (_) => widget.connect(),
              decoration: InputDecoration(
                labelText: 'Token operator',
                prefixIcon: const Icon(Icons.key_rounded),
                suffixIcon: IconButton(
                  tooltip: _hidden ? 'Tampilkan token' : 'Sembunyikan token',
                  onPressed: widget.connecting
                      ? null
                      : () => setState(() => _hidden = !_hidden),
                  icon: Icon(
                    _hidden
                        ? Icons.visibility_outlined
                        : Icons.visibility_off_outlined,
                    size: 21,
                  ),
                ),
              ),
            ),
            if (widget.error != null)
              Semantics(
                liveRegion: true,
                child: Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: Text(
                    widget.error!,
                    style: caption.copyWith(color: danger),
                  ),
                ),
              ),
            const SizedBox(height: 18),
            FilledButton(
              style: FilledButton.styleFrom(
                shape: const StadiumBorder(),
                minimumSize: const Size(48, 54),
              ),
              onPressed: widget.connecting ? null : widget.connect,
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      widget.connecting ? 'Menghubungkan…' : 'Hubungkan',
                    ),
                  ),
                  const Icon(Icons.arrow_forward_rounded, size: 21),
                ],
              ),
            ),
            const SizedBox(height: 8),
            TextButton.icon(
              onPressed: () => showGuide(context),
              style: TextButton.styleFrom(foregroundColor: mutedInk),
              icon: const Icon(Icons.help_outline_rounded, size: 18),
              label: const Text('Panduan koneksi'),
            ),
          ],
        ),
      );
      final top = wide
          ? math.max(350.0, box.maxHeight * .51)
          : (box.maxHeight - (kIsWeb ? 462 : 536)).clamp(154.0, 490.0);
      final intro = Stack(
        children: [
          Positioned.fill(
            child: RepaintBoundary(child: CustomPaint(painter: _Lamp(wide))),
          ),
          Padding(
            padding: EdgeInsets.fromLTRB(
              wide ? 52 : 24,
              top,
              wide ? 52 : 24,
              wide ? 60 : 28,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                BrandMark(size: wide ? 50 : 40),
                const SizedBox(height: 14),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    'Monitor Listrik',
                    style: heading.copyWith(
                      fontSize: wide ? 63 : 43,
                      fontWeight: FontWeight.w500,
                      letterSpacing: -1.9,
                    ),
                  ),
                ),
                const SizedBox(height: 7),
                Text(
                  'Pantau daya, suhu, dan aktivitas empat colokan.',
                  style: bodyStyle.copyWith(
                    fontSize: wide ? 19 : 16,
                    color: const Color(0xffced0d5),
                  ),
                ),
              ],
            ),
          ),
        ],
      );
      return SingleChildScrollView(
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: box.maxHeight),
          child: wide
              ? IntrinsicHeight(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(flex: 11, child: intro),
                      Expanded(
                        flex: 10,
                        child: Center(
                          child: Padding(
                            padding: const EdgeInsets.all(40),
                            child: form,
                          ),
                        ),
                      ),
                    ],
                  ),
                )
              : Column(
                  mainAxisAlignment: MainAxisAlignment.start,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    intro,
                    Center(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(24, 0, 24, 16),
                        child: form,
                      ),
                    ),
                  ],
                ),
        ),
      );
    },
  );
}

// Original pleated lampshade. Paints once at the actual screen density.
class _Lamp extends CustomPainter {
  const _Lamp(this.wide);
  final bool wide;
  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    final x = w * (wide ? .53 : .59), y = h * (wide ? .34 : .30);
    final radius = math.min(w * .31, h * .245);
    final wall = Offset.zero & size;
    final paint = Paint();
    canvas.save();
    canvas.clipRect(wall);
    canvas.drawRect(
      wall,
      paint
        ..shader =
            const RadialGradient(
              colors: [
                Color(0xfff3ba71),
                Color(0xff936137),
                Color(0xff39271d),
                night,
              ],
              stops: [0, .36, .70, 1],
            ).createShader(
              Rect.fromCircle(center: Offset(x, y), radius: radius * 2.75),
            ),
    );
    // Slatted wood catches the light at the edge of the room.
    final slat = radius * .105;
    for (var i = 0; i < 7; i++) {
      final left = w * .20 - i * slat;
      final rect = Rect.fromLTWH(left, 0, slat, h);
      canvas.drawRect(
        rect,
        paint
          ..shader = const LinearGradient(
            colors: [
              Color(0x950a0909),
              Color(0x900c0908),
              Color(0x51080808),
              Color(0x17ffc97a),
            ],
            stops: [0, .26, .89, 1],
          ).createShader(rect),
      );
    }
    canvas.save();
    canvas.translate(x, y);
    canvas.scale(radius);
    final stem = Rect.fromLTRB(-.044, -.65, .044, 2.9);
    canvas.drawRect(
      stem,
      paint
        ..shader = const LinearGradient(
          colors: [
            Color(0xff17110d),
            Color(0xff574333),
            Color(0xff241910),
            Color(0xff120f0e),
          ],
          stops: [0, .2, .46, 1],
        ).createShader(stem),
    );
    paint.shader = null;
    canvas.drawCircle(
      const Offset(0, -.64),
      .055,
      paint..color = const Color(0xff392010),
    );
    canvas.drawOval(
      const Rect.fromLTRB(-1, .46, 1, .68),
      paint..color = const Color(0xff51321e),
    );
    canvas.drawOval(
      const Rect.fromLTRB(-.975, .465, .975, .65),
      paint..color = const Color(0xffffd28a),
    );
    final shade = Path()
      ..moveTo(-.71, -.59)
      ..quadraticBezierTo(0, -.67, .71, -.59)
      ..lineTo(1, .56)
      ..quadraticBezierTo(0, .715, -1, .56)
      ..close();
    canvas.drawPath(
      shade,
      paint
        ..shader = const RadialGradient(
          colors: [
            Color(0xffffeca8),
            Color(0xffffce72),
            Color(0xffc78135),
            Color(0xff67401e),
          ],
          stops: [0, .4, .78, 1],
        ).createShader(const Rect.fromLTWH(-1.02, -1.25, 2.32, 2.32)),
    );
    canvas.save();
    canvas.clipPath(shade);
    for (int i = -27; i < 27; i++) {
      final a = math.sin(i * math.pi / 54),
          b = math.sin((i + 1) * math.pi / 54);
      final pleat = Path()
        ..moveTo(.68 * a, -.72)
        ..lineTo(.68 * b, -.72)
        ..lineTo(1.04 * b, .72)
        ..lineTo(1.04 * a, .72)
        ..close();
      canvas.drawPath(
        pleat,
        paint
          ..shader =
              LinearGradient(
                colors: const [
                  Color(0x500f0800),
                  Color(0x00ffdc92),
                  Color(0x35ffffdc),
                  Color(0x221f1004),
                ],
                stops: const [0, .24, .66, 1],
                transform: GradientRotation(-math.atan(.25 * a)),
              ).createShader(
                Rect.fromCenter(
                  center: Offset(.43 * (a + b), 0),
                  width: .86 * (b - a),
                  height: 1.5,
                ),
              ),
      );
    }
    canvas.restore();
    paint.shader = null;
    canvas.drawPath(
      shade,
      paint
        ..style = PaintingStyle.stroke
        ..strokeWidth = .021
        ..color = const Color(0xff4b301b),
    );
    canvas.restore();
    paint.style = PaintingStyle.fill;
    canvas.drawRect(
      wall,
      paint
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Color(0x44090400),
            Colors.transparent,
            Colors.transparent,
            night,
            night,
          ],
          stops: [0, .2, .41, .83, 1],
        ).createShader(wall),
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_Lamp old) => wide != old.wide;
}
