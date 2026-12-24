import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'api.dart';
import 'design.dart';
import 'series.dart';

// Trace palette for the shared chart style; interface chrome keeps its own.
const energyColor = Color(0xffbfabff);
const probes = [
  Color(0xff68ccff),
  Color(0xffef9fda),
  Color(0xffb3df79),
  Color(0xffffad70),
];

Color traceColor(Trace line) => switch (line.measure) {
  Measure.power => amber,
  Measure.energy => energyColor,
  Measure.temperature => probes[line.probe!],
};

// The same shape marks the sensor in the legend, on the trace and at the cursor.
class ProbeSymbol extends StatelessWidget {
  const ProbeSymbol(this.index, {super.key});
  final int index;
  @override
  Widget build(BuildContext context) =>
      CustomPaint(size: const Size.square(11), painter: _Symbol(index));
}

class _Symbol extends CustomPainter {
  const _Symbol(this.index);
  final int index;
  @override
  void paint(Canvas canvas, Size size) =>
      _mark(canvas, size.center(Offset.zero), index);
  @override
  bool shouldRepaint(_Symbol old) => index != old.index;
}

void _mark(Canvas canvas, Offset pt, int index) {
  final box = Rect.fromCenter(center: pt, width: 8, height: 8);
  final path = Path();
  switch (index) {
    case 0:
      path.addOval(box);
    case 1:
      path.addRect(box);
    case 2:
      path.addPolygon([
        pt + const Offset(0, -5),
        pt + const Offset(5, 4),
        pt + const Offset(-5, 4),
      ], true);
    case 3:
      path.addPolygon([
        pt + const Offset(0, -5),
        pt + const Offset(5, 0),
        pt + const Offset(0, 5),
        pt + const Offset(-5, 0),
      ], true);
  }
  canvas.drawPath(
    path,
    Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.8
      ..color = surface,
  );
  canvas.drawPath(path, Paint()..color = probes[index]);
}

// Use the actual span of the samples. The requested window may contain only
// a few seconds after startup, or cross midnight.
String _clock(int time, int span) {
  final clock = localStamp(DateTime.fromMillisecondsSinceEpoch(time))
      .split(' ')
      .last;
  return span < 300000 ? clock : clock.substring(0, 5);
}

class Trend extends StatelessWidget {
  const Trend({
    super.key,
    required this.lines,
    required this.axis,
    this.limit,
    this.compact = false,
    this.cursor,
    this.inspect,
  });
  final List<Trace> lines;
  final ChartScale axis;
  final int? limit, cursor;
  final bool compact;
  final ValueChanged<int>? inspect;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final rows = lines.first.rows;
      final start = rows.first.time, span = rows.last.time - start;
      final height = compact
          ? 143.0
          : box.maxWidth >= 650
          ? 265.0
          : 205.0;
      final left =
          10.0 +
          7.3 *
              math.max(
                readNumber(axis.low, axis.digits).length,
                readNumber(axis.high, axis.digits).length,
              );
      final plot = Rect.fromLTRB(left, 10, box.maxWidth - 9, height - 31);
      final painter = _Plot(lines, axis, plot, limit);
      final chart = RepaintBoundary(
        child: CustomPaint(size: Size(box.maxWidth, height), painter: painter),
      );
      if (inspect == null) return chart;
      void select(double x) {
        final ratio = ((x - plot.left) / plot.width).clamp(0.0, 1.0);
        final time = start + (span * ratio).round();
        inspect!(nearestSample(rows, time)?.time ?? time);
      }

      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapUp: (d) => select(d.localPosition.dx),
        onHorizontalDragStart: (d) => select(d.localPosition.dx),
        onHorizontalDragUpdate: (d) => select(d.localPosition.dx),
        child: CustomPaint(
          foregroundPainter: cursor == null
              ? null
              : _Cursor(lines, axis, plot, cursor!),
          child: chart,
        ),
      );
    },
  );
}

class _Plot extends CustomPainter {
  const _Plot(this.lines, this.axis, this.plot, this.limit);
  final List<Trace> lines;
  final ChartScale axis;
  final Rect plot;
  final int? limit;

  @override
  void paint(Canvas canvas, Size size) {
    final rows = lines.first.rows;
    final start = rows.first.time, duration = rows.last.time - start;
    final grid = Paint()
      ..color = border
      ..strokeWidth = .8;
    void text(String label, double x, double y, {double align = 0}) {
      final painter = TextPainter(
        text: TextSpan(
          text: label,
          style: const TextStyle(
            fontFamily: mono,
            fontSize: 11.5,
            color: mutedInk,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      painter.paint(
        canvas,
        Offset(
          (x - painter.width * align).clamp(
            0.0,
            math.max(0.0, size.width - painter.width),
          ),
          y - painter.height / 2,
        ),
      );
      painter.dispose();
    }

    double yFor(num v) => plot.bottom - axis.fraction(v) * plot.height;
    for (var i = 0; i <= axis.count; i++) {
      final v = axis.low + i * axis.step;
      final y = yFor(v);
      canvas.drawLine(Offset(plot.left, y), Offset(plot.right, y), grid);
      text(readNumber(v, axis.digits), plot.left - 9, y, align: 1);
    }
    final divisions = math.min(
      duration ~/ 1000,
      (plot.width / 90).floor().clamp(1, 6),
    );
    for (var i = 0; i <= divisions; i++) {
      final f = divisions == 0 ? .5 : i / divisions;
      final x = plot.left + plot.width * f;
      text(
        _clock(start + (duration * f).round(), duration),
        x,
        size.height - 10,
        align: f,
      );
      if (i > 0 && i < divisions) {
        final guide = Paint()..color = border.withValues(alpha: .5);
        canvas.drawLine(Offset(x, plot.top), Offset(x, plot.bottom), guide);
      }
    }
    final threshold = limit;
    if (threshold != null && threshold >= axis.low && threshold <= axis.high) {
      final y = yFor(threshold);
      final alarm = Paint()
        ..color = danger
        ..strokeWidth = 1.6;
      for (var x = plot.left; x < plot.right; x += 9) {
        canvas.drawLine(
          Offset(x, y),
          Offset(math.min(x + 5, plot.right), y),
          alarm,
        );
      }
    }
    final markers = <(Offset, int)>[];
    for (final line in lines) {
      final color = traceColor(line);
      final stroke = Paint()
        ..color = color
        ..strokeWidth = 2.2
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round;
      final fill = Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [color.withValues(alpha: .24), color.withValues(alpha: .015)],
        ).createShader(plot);
      final graph = Path(), area = Path();
      Offset? previous;
      int? lastTime;
      double firstX = 0;
      // Stagger the markers so equal readings still reveal both series.
      final stride =
          plot.width / math.max(1, (plot.width / 175).round().clamp(1, 6));
      var nextMark = plot.left + stride * ((line.probe ?? 0) + .5) / 4;
      void end() {
        if (previous == null) return;
        if (firstX == previous!.dx) {
          canvas.drawCircle(previous!, 2.6, Paint()..color = color);
        }
        if (lines.length == 1) {
          area
            ..lineTo(previous!.dx, plot.bottom)
            ..lineTo(firstX, plot.bottom)
            ..close();
        }
        previous = null;
      }

      for (final row in rows) {
        final v = line.value(row);
        if (v == null) {
          end();
          continue;
        }
        if (lastTime != null &&
            (row.time < lastTime || row.time - lastTime >= breakMs)) {
          end();
        }
        final x = duration <= 0
            ? plot.center.dx
            : plot.left + (row.time - start) / duration * plot.width;
        final y = yFor(v);
        if (previous == null) {
          graph.moveTo(x, y);
          if (lines.length == 1) area.moveTo(x, y);
          firstX = x;
        } else {
          graph.lineTo(x, y);
          if (lines.length == 1) area.lineTo(x, y);
        }
        previous = Offset(x, y);
        if (lines.length > 1 && x >= nextMark) {
          if (x - nextMark < stride / 2) markers.add((previous!, line.probe!));
          do {
            nextMark += stride;
          } while (x >= nextMark);
        }
        lastTime = row.time;
      }
      final last = previous;
      end();
      if (lines.length == 1) canvas.drawPath(area, fill);
      canvas.drawPath(graph, stroke);
      if (last != null) {
        canvas.drawCircle(last, 5, Paint()..color = surface);
        canvas.drawCircle(last, 3.5, Paint()..color = color);
      }
    }
    for (final (point, index) in markers) {
      _mark(canvas, point, index);
    }
  }

  @override
  bool shouldRepaint(_Plot old) =>
      old.lines.length != lines.length ||
      old.lines.first != lines.first ||
      old.plot != plot ||
      old.axis.low != axis.low ||
      old.axis.step != axis.step ||
      old.axis.count != axis.count ||
      old.axis.digits != axis.digits ||
      old.limit != limit;
}

class _Cursor extends CustomPainter {
  const _Cursor(this.lines, this.axis, this.plot, this.time);
  final List<Trace> lines;
  final ChartScale axis;
  final Rect plot;
  final int time;
  @override
  void paint(Canvas canvas, Size size) {
    final rows = lines.first.rows;
    final span = rows.last.time - rows.first.time;
    final x = span <= 0
        ? plot.center.dx
        : plot.left + plot.width * (time - rows.first.time) / span;
    canvas.drawLine(
      Offset(x, plot.top),
      Offset(x, plot.bottom),
      Paint()..color = ink,
    );
    final row = nearestSample(rows, time);
    if (row == null) return;
    for (final line in lines) {
      final v = line.value(row);
      if (v == null) continue;
      final center = Offset(x, plot.bottom - plot.height * axis.fraction(v));
      if (line.probe != null) {
        _mark(canvas, center, line.probe!);
      } else {
        canvas.drawCircle(center, 6, Paint()..color = night);
        canvas.drawCircle(center, 4, Paint()..color = traceColor(line));
      }
    }
  }

  @override
  bool shouldRepaint(_Cursor old) =>
      old.time != time || old.lines != lines || old.plot != plot;
}
