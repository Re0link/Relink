import 'dart:math' as math;
import 'dart:ui' show PointMode, lerpDouble;

import 'package:material_ui/material_ui.dart';

enum ProcessGlyph {
  thought,
  memory,
  book,
  state,
  file,
  write,
  edit,
  search,
  folder,
  image,
  terminal,
  code,
  jobs,
  webSearch,
  browser,
  sliders,
  openApp,
  apps,
  windows,
  scan,
  camera,
  pointer,
  tap,
  hold,
  up,
  down,
  left,
  right,
  scroll,
  keyboard,
  key,
  plan,
  choices,
  question,
  team,
  calendar,
  message,
  reply,
  tool,
  chevron,
}

class ProcessGlyphPainter extends CustomPainter {
  ProcessGlyphPainter(this.glyph, this.color, [this.motion])
    : _panel = false,
      super(repaint: motion);

  ProcessGlyphPainter.panel(this.glyph, this.color, [this.motion])
    : _panel = true,
      super(repaint: motion);

  final ProcessGlyph glyph;
  final Color color;
  final AnimationController? motion;
  final bool _panel;

  static const _center = Offset(12, 12);
  static final _bulb = Path()
    ..fillType = PathFillType.evenOdd
    ..moveTo(12, 0.125)
    ..cubicTo(16.711, 0.125, 20.625, 3.689, 20.625, 8.5)
    ..cubicTo(20.625, 10.934, 19.572, 12.552, 18.668, 13.826)
    ..cubicTo(17.716, 15.168, 17.125, 15.937, 17.125, 17)
    ..lineTo(17.125, 19.5)
    ..cubicTo(17.125, 20.819, 16.152, 21.906, 14.885, 22.093)
    ..cubicTo(14.869, 22.133, 14.854, 22.17, 14.84, 22.201)
    ..cubicTo(14.759, 22.378, 14.644, 22.578, 14.543, 22.755)
    ..lineTo(14.457, 22.905)
    ..cubicTo(14.417, 22.976, 14.307, 23.189, 14.131, 23.376)
    ..lineTo(14.051, 23.454)
    ..lineTo(13.918, 23.563)
    ..cubicTo(13.826, 23.629, 13.728, 23.687, 13.624, 23.733)
    ..lineTo(13.464, 23.795)
    ..lineTo(13.356, 23.825)
    ..cubicTo(13.107, 23.885, 12.868, 23.875, 12.786, 23.875)
    ..lineTo(11.214, 23.875)
    ..cubicTo(11.121, 23.875, 10.822, 23.888, 10.536, 23.795)
    ..cubicTo(10.319, 23.724, 10.119, 23.608, 9.949, 23.454)
    ..cubicTo(9.726, 23.252, 9.589, 22.986, 9.543, 22.905)
    ..lineTo(9.457, 22.755)
    ..cubicTo(9.356, 22.578, 9.241, 22.378, 9.16, 22.201)
    ..cubicTo(9.146, 22.17, 9.131, 22.133, 9.114, 22.093)
    ..cubicTo(7.848, 21.906, 6.875, 20.819, 6.875, 19.5)
    ..lineTo(6.875, 17)
    ..cubicTo(6.875, 15.935, 6.283, 15.159, 5.332, 13.814)
    ..cubicTo(4.43, 12.54, 3.375, 10.92, 3.375, 8.5)
    ..cubicTo(3.375, 3.689, 7.289, 0.125, 12, 0.125)
    ..close()
    ..moveTo(9.125, 19.5)
    ..cubicTo(9.125, 19.707, 9.293, 19.875, 9.5, 19.875)
    ..lineTo(14.5, 19.875)
    ..cubicTo(14.707, 19.875, 14.875, 19.707, 14.875, 19.5)
    ..lineTo(14.875, 18.125)
    ..lineTo(9.125, 18.125)
    ..lineTo(9.125, 19.5)
    ..close()
    ..moveTo(12, 2.375)
    ..cubicTo(8.431, 2.375, 5.625, 5.031, 5.625, 8.5)
    ..cubicTo(5.625, 10.185, 6.32, 11.316, 7.168, 12.515)
    ..cubicTo(7.803, 13.413, 8.664, 14.496, 8.99, 15.875)
    ..lineTo(15.01, 15.875)
    ..cubicTo(15.337, 14.497, 16.197, 13.419, 16.832, 12.524)
    ..cubicTo(17.678, 11.332, 18.375, 10.2, 18.375, 8.5)
    ..cubicTo(18.375, 5.031, 15.569, 2.375, 12, 2.375)
    ..close();
  static final _bulbHighlight = Path()
    ..moveTo(8.1, 8.1)
    ..arcToPoint(const Offset(10.7, 5.2), radius: const Radius.circular(4.1));
  static final _bulbRays = Path()
    ..moveTo(12, .95)
    ..lineTo(12, 2.25)
    ..moveTo(4.85, 3.65)
    ..lineTo(5.75, 4.55)
    ..moveTo(19.15, 3.65)
    ..lineTo(18.25, 4.55);
  static final _reply = Path()
    ..moveTo(8.2, 4.9)
    ..lineTo(15.8, 4.9)
    ..quadraticBezierTo(20.3, 4.9, 20.3, 9.2)
    ..lineTo(20.3, 12.1)
    ..quadraticBezierTo(20.3, 16.2, 15.8, 16.2)
    ..lineTo(10, 16.2)
    ..lineTo(5.9, 19.3)
    ..lineTo(6.2, 15.8)
    ..quadraticBezierTo(3.7, 14.8, 3.7, 11.8)
    ..lineTo(3.7, 9.2)
    ..quadraticBezierTo(3.7, 4.9, 8.2, 4.9)
    ..close()
    ..moveTo(8, 9.4)
    ..lineTo(16, 9.4)
    ..moveTo(8, 12.5)
    ..lineTo(13.4, 12.5);
  static final _panelMeridians = Path()
    ..moveTo(12, 3)
    ..arcToPoint(const Offset(12, 21), radius: const Radius.circular(13.5))
    ..moveTo(12, 3)
    ..arcToPoint(
      const Offset(12, 21),
      radius: const Radius.circular(13.5),
      clockwise: false,
    );
  static final _memoryCard = Path()
    ..moveTo(7.5, 6.8)
    ..lineTo(7.5, 5.4)
    ..cubicTo(7.5, 4.5, 8.2, 3.8, 9.1, 3.8)
    ..lineTo(16.9, 3.8)
    ..cubicTo(17.8, 3.8, 18.5, 4.5, 18.5, 5.4)
    ..lineTo(18.5, 13.8);
  static final _bookLeft = Path()
    ..moveTo(12, 6.4)
    ..cubicTo(10.2, 5, 7.4, 4.6, 4.5, 5.3)
    ..lineTo(4.5, 18.2)
    ..cubicTo(7.4, 17.5, 10.2, 17.9, 12, 19.3);
  static final _bookRight = Path()
    ..moveTo(12, 6.4)
    ..cubicTo(13.8, 5, 16.6, 4.6, 19.5, 5.3)
    ..lineTo(19.5, 18.2)
    ..cubicTo(16.6, 17.5, 13.8, 17.9, 12, 19.3);
  static final _file = Path()
    ..moveTo(6.5, 3.6)
    ..lineTo(13.6, 3.6)
    ..lineTo(18.4, 8.4)
    ..lineTo(18.4, 18.6)
    ..cubicTo(18.4, 19.6, 17.6, 20.4, 16.6, 20.4)
    ..lineTo(6.5, 20.4)
    ..cubicTo(5.5, 20.4, 4.7, 19.6, 4.7, 18.6)
    ..lineTo(4.7, 5.4)
    ..cubicTo(4.7, 4.4, 5.5, 3.6, 6.5, 3.6)
    ..close()
    ..moveTo(13.4, 3.8)
    ..lineTo(13.4, 8.6)
    ..lineTo(18.2, 8.6);
  static final _openApp = Path()
    ..moveTo(10, 4)
    ..lineTo(6, 4)
    ..quadraticBezierTo(3, 4, 3, 7)
    ..lineTo(3, 18)
    ..quadraticBezierTo(3, 21, 6, 21)
    ..lineTo(17, 21)
    ..quadraticBezierTo(20, 21, 20, 18)
    ..lineTo(20, 14);
  static final _rearWindow = Path()
    ..moveTo(3, 9)
    ..lineTo(3, 17)
    ..quadraticBezierTo(3, 20, 6, 20)
    ..lineTo(16, 20);
  static final _corners = Path()
    ..moveTo(8, 3)
    ..lineTo(6, 3)
    ..quadraticBezierTo(3, 3, 3, 6)
    ..lineTo(3, 8)
    ..moveTo(16, 3)
    ..lineTo(18, 3)
    ..quadraticBezierTo(21, 3, 21, 6)
    ..lineTo(21, 8)
    ..moveTo(8, 21)
    ..lineTo(6, 21)
    ..quadraticBezierTo(3, 21, 3, 18)
    ..lineTo(3, 16)
    ..moveTo(16, 21)
    ..lineTo(18, 21)
    ..quadraticBezierTo(21, 21, 21, 18)
    ..lineTo(21, 16);
  static final _chevron = Path()
    ..moveTo(9.5, 6.5)
    ..lineTo(15, 12)
    ..lineTo(9.5, 17.5);

  double get _ms => (motion?.lastElapsedDuration?.inMicroseconds ?? 0) / 1000;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 24, size.height / 24);
    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = _panel ? 1.55 : 1.8
      ..strokeJoin = StrokeJoin.round
      ..strokeCap = StrokeCap.round;
    late final phase = _ms % 1350 / 1350;
    late final pulse = math.sin(phase * math.pi);
    switch (glyph) {
      case ProcessGlyph.thought:
        _thought(canvas, stroke);
      case ProcessGlyph.memory:
        final t = _ms % 1500 / 1500;
        final lift = switch (t) {
          < .45 => _between(t, 0, .45, 0, -2.4, _peek),
          < .65 => _between(t, .45, .65, -2.4, -1.8, _peek),
          _ => _between(t, .65, 1, -1.8, 0, _peek),
        };
        canvas.save();
        canvas.translate(0, lift);
        canvas.drawPath(_memoryCard, stroke);
        canvas.restore();
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            const Rect.fromLTWH(4.8, 7.2, 11.2, 13),
            const Radius.circular(2.6),
          ),
          stroke,
        );
        canvas.drawLine(
          const Offset(8, 11.4),
          const Offset(12.8, 11.4),
          stroke,
        );
        canvas.drawLine(
          const Offset(8, 14.8),
          const Offset(11.2, 14.8),
          stroke,
        );
      case ProcessGlyph.book:
        final t = _ms % 1350 / 1350;
        const easing = Cubic(.45, 0, .25, 1);
        final turn = t < .5
            ? _between(t, 0, .5, 0, 1, easing)
            : _between(t, .5, 1, 1, 0, easing);
        canvas.drawPath(_bookLeft, stroke);
        canvas.drawLine(const Offset(12, 6.4), const Offset(12, 19.3), stroke);
        canvas.save();
        canvas.translate(12, 0);
        canvas.scale(1 - .58 * turn, 1);
        canvas.translate(-12, 0);
        canvas.drawPath(
          _bookRight,
          stroke..color = color.withValues(alpha: .95 - .4 * turn),
        );
        canvas.restore();
      case ProcessGlyph.state:
        if (motion != null) {
          final phase = (_ms % 1500 / 1050).clamp(0.0, 1.0);
          final wave = const Cubic(.2, .8, .3, 1).transform(phase);
          canvas.drawCircle(
            _center,
            5.5 * (.8 + .85 * wave),
            stroke
              ..strokeWidth = 1.6 * (.8 + .85 * wave)
              ..color = color.withValues(alpha: .85 * (1 - wave)),
          );
        }
        canvas.drawCircle(
          _center,
          7.8,
          stroke
            ..strokeWidth = 1.75
            ..color = color.withValues(alpha: .38),
        );
        canvas.drawCircle(_center, 3.1, Paint()..color = color);
      case ProcessGlyph.file:
        canvas.drawPath(_file, stroke);
        _line(canvas, stroke, 8, 12.5, 15.3, 12.5);
        _line(canvas, stroke, 8, 16, 12.5, 16);
        if (motion != null) {
          final y = 11 + 7 * phase;
          stroke.color = color.withValues(alpha: .55 * pulse);
          _line(canvas, stroke, 6.8, y, 16.2, y);
        }
      case ProcessGlyph.write:
        canvas.drawPath(_file, stroke);
        _writeLine(canvas, stroke, 12.6, 6.5, _ms);
        _writeLine(canvas, stroke, 15.9, 4.6, _ms - 280);
      case ProcessGlyph.edit:
        _line(canvas, stroke, 4, 20, 20, 20);
        canvas.save();
        canvas.translate(1.4 * pulse, -1.4 * pulse);
        _outline(canvas, stroke, const [
          Offset(4, 17),
          Offset(5.2, 12.4),
          Offset(15.1, 2.5),
          Offset(19.2, 6.6),
          Offset(9.3, 16.5),
          Offset(4, 17),
        ]);
        _line(canvas, stroke, 12.7, 5.2, 16.5, 9);
        canvas.restore();
      case ProcessGlyph.search:
        canvas.save();
        canvas.translate(1.3 * pulse, -1.3 * pulse);
        canvas.drawCircle(const Offset(10.1, 10.1), 5.9, stroke);
        _line(canvas, stroke, 14.4, 14.4, 20, 20);
        canvas.restore();
      case ProcessGlyph.folder:
        _outline(canvas, stroke, const [
          Offset(3, 18.5),
          Offset(3, 5),
          Offset(9.5, 5),
          Offset(12, 7.5),
          Offset(20, 7.5),
          Offset(20, 10.5),
        ]);
        final lip = 10.5 - pulse;
        _line(canvas, stroke, 3, 18.5, 6, lip);
        _line(canvas, stroke, 6, lip, 22, lip);
        _line(canvas, stroke, 22, lip, 19, 18.5);
        _line(canvas, stroke, 19, 18.5, 3, 18.5);
      case ProcessGlyph.image:
        _frame(canvas, stroke, const Rect.fromLTRB(3.4, 4.5, 20.6, 19.5));
        canvas.drawCircle(Offset(15.9, 9.1 - pulse), 1.3, stroke);
        _outline(canvas, stroke, const [
          Offset(4, 17),
          Offset(9, 11.8),
          Offset(13, 16),
          Offset(15, 13.8),
          Offset(20, 18.4),
        ]);
      case ProcessGlyph.terminal:
        _frame(canvas, stroke, const Rect.fromLTRB(2.7, 4.3, 21.3, 19.7));
        _outline(canvas, stroke, const [
          Offset(6.7, 8.9),
          Offset(10, 12),
          Offset(6.7, 15.1),
        ]);
        if (motion == null || phase < .59) {
          _line(canvas, stroke, 12.5, 15, 17.4, 15);
        }
      case ProcessGlyph.code:
        final shift = 1.15 * pulse;
        canvas.save();
        canvas.translate(-shift, 0);
        _outline(canvas, stroke, const [
          Offset(7.7, 7.8),
          Offset(3.2, 12),
          Offset(7.7, 16.2),
        ]);
        canvas.translate(2 * shift, 0);
        _outline(canvas, stroke, const [
          Offset(16.3, 7.8),
          Offset(20.8, 12),
          Offset(16.3, 16.2),
        ]);
        canvas.restore();
        _line(canvas, stroke, 14.1, 5.8, 9.9, 18.2);
      case ProcessGlyph.jobs:
        canvas.drawCircle(_center, 8.4, stroke);
        _line(canvas, stroke, 12, 12, 12, 7);
        final angle = motion == null ? 0.0 : phase * 2 * math.pi;
        _line(
          canvas,
          stroke,
          12,
          12,
          12 + 4.5 * math.cos(angle),
          12 + 4.5 * math.sin(angle),
        );
      case ProcessGlyph.webSearch:
        if (_panel) {
          stroke.strokeWidth = 1.75;
          canvas.drawCircle(_center, 9, stroke);
          _line(canvas, stroke, 3.6, 9, 20.4, 9);
          _line(canvas, stroke, 3.6, 15, 20.4, 15);
          canvas.save();
          canvas.translate(12, 0);
          canvas.scale(1 - .25 * pulse, 1);
          canvas.translate(-12, 0);
          canvas.drawPath(_panelMeridians, stroke);
          canvas.restore();
        } else {
          canvas.drawCircle(_center, 8.4, stroke);
          canvas.drawOval(
            Rect.fromCenter(
              center: _center,
              width: 7 - 3.2 * pulse,
              height: 16.8,
            ),
            stroke,
          );
          _line(canvas, stroke, 3.6, 12, 20.4, 12);
        }
      case ProcessGlyph.browser:
        _frame(canvas, stroke, const Rect.fromLTRB(3, 4, 21, 19.7));
        _line(canvas, stroke, 3, 8.5, 21, 8.5);
        canvas.save();
        canvas.translate(1.8 * pulse, 0);
        _outline(canvas, stroke, const [
          Offset(9, 11),
          Offset(15.5, 13.9),
          Offset(12.5, 14.6),
          Offset(11.2, 17.3),
          Offset(9, 11),
        ]);
        canvas.restore();
      case ProcessGlyph.sliders:
        _line(canvas, stroke, 3, 8, 6, 8);
        canvas.drawCircle(const Offset(8.5, 8), 2.5, stroke);
        _line(canvas, stroke, 11, 8, 21, 8);
        _line(canvas, stroke, 3, 16, 13, 16);
        canvas.drawCircle(const Offset(15.5, 16), 2.5, stroke);
        _line(canvas, stroke, 18, 16, 21, 16);
      case ProcessGlyph.openApp:
        canvas.drawPath(_openApp, stroke);
        _line(canvas, stroke, 11, 13, 20, 4);
        _outline(canvas, stroke, const [
          Offset(14, 4),
          Offset(20, 4),
          Offset(20, 10),
        ]);
      case ProcessGlyph.apps:
        for (final rect in const [
          Rect.fromLTWH(3, 3, 7, 7),
          Rect.fromLTWH(14, 3, 7, 7),
          Rect.fromLTWH(3, 14, 7, 7),
          Rect.fromLTWH(14, 14, 7, 7),
        ]) {
          _frame(canvas, stroke, rect);
        }
      case ProcessGlyph.windows:
        _frame(canvas, stroke, const Rect.fromLTRB(7, 4, 21, 16));
        canvas.drawPath(_rearWindow, stroke);
      case ProcessGlyph.scan:
        canvas.drawPath(_corners, stroke);
        _line(canvas, stroke, 7, 10, 17, 10);
        _line(canvas, stroke, 7, 14, 14, 14);
      case ProcessGlyph.camera:
        canvas.drawPath(_corners, stroke);
        canvas.drawCircle(_center, 4.2, stroke);
      case ProcessGlyph.pointer:
        _outline(canvas, stroke, const [
          Offset(4, 4),
          Offset(20, 10),
          Offset(14, 12),
          Offset(20, 18),
          Offset(18, 20),
          Offset(12, 14),
          Offset(10, 20),
          Offset(4, 4),
        ]);
      case ProcessGlyph.tap:
      case ProcessGlyph.hold:
        canvas.drawCircle(_center, 4, stroke);
        if (glyph == ProcessGlyph.hold) {
          canvas.drawCircle(_center, 9, stroke);
        } else {
          canvas.drawPoints(PointMode.lines, const [
            Offset(12, 2),
            Offset(12, 5),
            Offset(12, 19),
            Offset(12, 22),
            Offset(2, 12),
            Offset(5, 12),
            Offset(19, 12),
            Offset(22, 12),
          ], stroke);
        }
      case ProcessGlyph.scroll:
        _line(canvas, stroke, 12, 3, 12, 21);
        _outline(canvas, stroke, const [
          Offset(7, 8),
          Offset(12, 3),
          Offset(17, 8),
        ]);
        _outline(canvas, stroke, const [
          Offset(7, 16),
          Offset(12, 21),
          Offset(17, 16),
        ]);
      case ProcessGlyph.keyboard:
        _frame(canvas, stroke, const Rect.fromLTRB(2, 5, 22, 19));
        _line(canvas, stroke, 8, 15.5, 16, 15.5);
        canvas.drawPoints(PointMode.points, const [
          Offset(6, 9),
          Offset(10, 9),
          Offset(14, 9),
          Offset(18, 9),
          Offset(6, 12),
          Offset(10, 12),
          Offset(14, 12),
          Offset(18, 12),
        ], stroke);
      case ProcessGlyph.key:
        _frame(canvas, stroke, const Rect.fromLTRB(4, 4, 20, 20));
        _outline(canvas, stroke, const [
          Offset(8, 12),
          Offset(8, 15),
          Offset(16, 15),
          Offset(16, 12),
        ]);
      case ProcessGlyph.up:
      case ProcessGlyph.down:
      case ProcessGlyph.left:
      case ProcessGlyph.right:
        canvas.translate(12, 12);
        canvas.rotate(switch (glyph) {
          ProcessGlyph.up => math.pi / 2,
          ProcessGlyph.down => -math.pi / 2,
          ProcessGlyph.right => math.pi,
          _ => 0,
        });
        canvas.translate(-12, -12);
        _line(canvas, stroke, 4, 12, 20, 12);
        _outline(canvas, stroke, const [
          Offset(11, 5),
          Offset(4, 12),
          Offset(11, 19),
        ]);
      case ProcessGlyph.plan:
        _outline(canvas, stroke, const [
          Offset(3.5, 8),
          Offset(5.7, 10.1),
          Offset(9.5, 5.8),
        ]);
        _line(canvas, stroke, 12.4, 8, 20.3, 8);
        _line(canvas, stroke, 12.4, 16, 20.3, 16);
        stroke.color = color.withValues(alpha: 1 - .55 * pulse);
        _outline(canvas, stroke, const [
          Offset(3.5, 16),
          Offset(5.7, 18.1),
          Offset(9.5, 13.8),
        ]);
      case ProcessGlyph.choices:
        canvas.drawCircle(const Offset(5.8, 7), 3, stroke);
        canvas.drawCircle(const Offset(5.8, 17), 3, stroke);
        _line(canvas, stroke, 12, 7, 21, 7);
        _line(canvas, stroke, 12, 17, 19, 17);
        stroke.style = PaintingStyle.fill;
        canvas.drawCircle(const Offset(5.8, 7), 1.2 + .55 * pulse, stroke);
      case ProcessGlyph.question:
      case ProcessGlyph.message:
        _frame(canvas, stroke, const Rect.fromLTRB(3, 4, 21, 17));
        _outline(canvas, stroke, const [
          Offset(6.5, 17),
          Offset(6.5, 21),
          Offset(11, 17),
        ]);
        if (glyph == ProcessGlyph.question) {
          canvas.drawArc(
            const Rect.fromLTWH(9.6, 6.5, 4.8, 4.4),
            math.pi,
            1.25 * math.pi,
            false,
            stroke,
          );
          stroke.color = color.withValues(alpha: 1 - .55 * pulse);
          _line(canvas, stroke, 12, 13.7, 12.1, 13.7);
        } else {
          for (var i = 0; i < 3; i++) {
            final x = 7.5 + 4.5 * i;
            final lift = motion == null
                ? 0.0
                : math.max(0.0, math.sin((phase - .16 * i) * 2 * math.pi));
            _line(canvas, stroke, x, 10.5 - lift, x + .4, 10.5 - lift);
          }
        }
      case ProcessGlyph.reply:
        canvas.drawPath(_reply, stroke);
      case ProcessGlyph.team:
        canvas.drawCircle(const Offset(8.4, 8), 3, stroke);
        canvas.drawArc(
          const Rect.fromLTRB(2.8, 13, 14, 23),
          math.pi,
          math.pi,
          false,
          stroke,
        );
        canvas.save();
        canvas.translate(0, -1.5 * pulse);
        canvas.drawCircle(const Offset(17.4, 9.5), 2.3, stroke);
        canvas.drawArc(
          const Rect.fromLTRB(14.6, 14, 22, 21.4),
          math.pi * 1.27,
          math.pi * .73,
          false,
          stroke,
        );
        canvas.restore();
      case ProcessGlyph.calendar:
        _frame(canvas, stroke, const Rect.fromLTRB(3.2, 5.8, 20.8, 20.3));
        _line(canvas, stroke, 3.2, 10.2, 20.8, 10.2);
        _line(canvas, stroke, 8, 3.5, 8, 7.5);
        _line(canvas, stroke, 16, 3.5, 16, 7.5);
        canvas.drawCircle(const Offset(12, 15.2), 1.25 + .6 * pulse, stroke);
      case ProcessGlyph.tool:
        canvas.save();
        canvas.translate(-.8 * pulse, .8 * pulse);
        _outline(canvas, stroke, const [
          Offset(7, 11),
          Offset(4, 14),
          Offset(4, 18),
          Offset(6, 20),
          Offset(10, 20),
          Offset(14, 16),
        ]);
        canvas.restore();
        canvas.save();
        canvas.translate(.8 * pulse, -.8 * pulse);
        _outline(canvas, stroke, const [
          Offset(17, 13),
          Offset(20, 10),
          Offset(20, 6),
          Offset(18, 4),
          Offset(14, 4),
          Offset(10, 8),
        ]);
        canvas.restore();
        _line(canvas, stroke, 8.5, 15.5, 15.5, 8.5);
      case ProcessGlyph.chevron:
        canvas.drawPath(_chevron, stroke..strokeWidth = 2);
    }
    canvas.restore();
  }

  static const _peek = Cubic(.22, 1.25, .36, 1);

  static void _line(
    Canvas canvas,
    Paint stroke,
    double x,
    double y,
    double endX,
    double endY,
  ) => canvas.drawLine(Offset(x, y), Offset(endX, endY), stroke);

  static void _frame(Canvas canvas, Paint stroke, Rect rect) =>
      canvas.drawRRect(
        RRect.fromRectAndRadius(rect, const Radius.circular(2.7)),
        stroke,
      );

  static void _outline(Canvas canvas, Paint stroke, List<Offset> points) =>
      canvas.drawPoints(PointMode.polygon, points, stroke);

  void _thought(Canvas canvas, Paint stroke) {
    canvas.save();
    canvas.translate(2.28, 3.7);
    canvas.scale(.81);
    canvas.drawPath(_bulb, Paint()..color = color);
    canvas.drawPath(
      _bulbHighlight,
      stroke
        ..strokeWidth = 1.65
        ..color = color.withValues(alpha: color.a * .45),
    );
    canvas.restore();
    final glow = motion == null
        ? .78
        : .62 + .16 * math.cos(_ms * math.pi / 900);
    canvas.drawPath(
      _bulbRays,
      stroke
        ..strokeWidth = 1.85
        ..color = color.withValues(alpha: color.a * glow),
    );
  }

  void _writeLine(
    Canvas canvas,
    Paint stroke,
    double y,
    double length,
    double ms,
  ) {
    final t = motion != null && ms >= 0 ? ms % 1400 / 1400 : .55;
    final extent = _between(t.clamp(0.0, .55), 0, .55, 0, 10, Curves.easeInOut);
    if (extent <= 0) return;
    final opacity = t < .55
        ? _between(t, 0, .55, .35, 1, Curves.easeInOut)
        : _between(t, .55, 1, 1, .45, Curves.easeInOut);
    canvas.drawLine(
      Offset(8.3, y),
      Offset(8.3 + math.min(extent, length), y),
      stroke..color = color.withValues(alpha: opacity),
    );
  }

  static double _between(
    double t,
    double start,
    double end,
    double from,
    double to,
    Curve curve,
  ) => lerpDouble(
    from,
    to,
    curve.transform(((t - start) / (end - start)).clamp(0.0, 1.0)),
  )!;

  @override
  bool shouldRepaint(covariant ProcessGlyphPainter oldDelegate) =>
      glyph != oldDelegate.glyph ||
      color != oldDelegate.color ||
      _panel != oldDelegate._panel ||
      motion != oldDelegate.motion;
}
