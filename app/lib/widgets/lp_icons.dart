import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../core/theme.dart';

/// The app's own icons, drawn around the record: a black or white disc with
/// the red label in the middle. The cut-outs (grooves, arrows) are really
/// transparent, so the icons sit well on the tinted album pages too.
enum LpGlyph {
  home,
  library,
  playlists,
  search,

  /// Not liked yet: the heart drawn in outline.
  like,

  /// Liked: the full heart with the red label.
  liked,
  play,
  pause,
  download,
  upload,
  shuffle,
  repeat,
  repeatOne,
  queue,
  settings,
}

/// An [LpGlyph] sized and colored like an [Icon] (it follows the IconTheme,
/// so it works in IconButton, NavigationBar and ListTile).
class LpIcon extends StatelessWidget {
  const LpIcon(this.glyph, {super.key, this.size, this.color, this.label, this.semanticLabel});

  final LpGlyph glyph;
  final double? size;

  /// The disc and lines (default: the IconTheme color).
  final Color? color;

  /// The label in the middle (default: the red of the app).
  final Color? label;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final theme = IconTheme.of(context);
    final side = size ?? theme.size ?? 24;
    final icon = SizedBox.square(
      dimension: side,
      child: CustomPaint(
        painter: LpIconPainter(
          glyph,
          color: color ?? theme.color ?? LpColors.textPrimary,
          label: label ?? LpColors.accentBright,
        ),
      ),
    );
    return semanticLabel == null
        ? ExcludeSemantics(child: icon)
        : Semantics(label: semanticLabel, child: icon);
  }
}

class LpIconPainter extends CustomPainter {
  LpIconPainter(this.glyph, {required this.color, required this.label});

  final LpGlyph glyph;
  final Color color;
  final Color label;

  /// White of the play/pause marks on the red label.
  static const _mark = Color(0xFFF7F7F7);

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.shortestSide / 24;
    canvas.save();
    canvas.translate((size.width - 24 * s) / 2, (size.height - 24 * s) / 2);
    canvas.scale(s);
    // A layer of its own: the cut-outs clear only this icon.
    canvas.saveLayer(const Rect.fromLTWH(-2, -2, 28, 28), Paint());
    _draw(canvas);
    canvas.restore();
    canvas.restore();
  }

  Paint get _fill => Paint()..color = color;
  Paint get _red => Paint()..color = label;
  Paint _line([double width = 1.8, Color? c]) => Paint()
    ..color = c ?? color
    ..style = PaintingStyle.stroke
    ..strokeWidth = width
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.round;
  Paint _cut([double? width]) {
    final p = Paint()
      ..color = const Color(0xFF000000)
      ..blendMode = BlendMode.dstOut;
    if (width != null) {
      p
        ..style = PaintingStyle.stroke
        ..strokeWidth = width
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round;
    }
    return p;
  }

  /// A groove: a thin ring a little darker than the disc.
  Paint get _groove => Paint()
    ..color = Colors.black.withValues(alpha: 0.35)
    ..style = PaintingStyle.stroke
    ..strokeWidth = 0.5;

  void _circle(Canvas c, double x, double y, double r, Paint p) => c.drawCircle(Offset(x, y), r, p);

  /// A small record: the disc, its red label and the hole.
  void _record(Canvas c, double x, double y, double r) {
    _circle(c, x, y, r, _fill);
    _circle(c, x, y, r * 0.44, _red);
    if (r > 4) _circle(c, x, y, r * 0.12, _cut());
  }

  /// A record half out of its sleeve, with room on the sleeve for a mark.
  void _sleeved(Canvas c) {
    _circle(c, 12, 10, 7.6, _fill);
    _circle(c, 12, 10, 5.6, _groove..strokeWidth = 0.7);
    _circle(c, 12, 10, 3.3, _red);
    // A gap: the record is behind.
    c.drawRect(const Rect.fromLTRB(2, 8.8, 22, 22), _cut());
    c.drawRect(const Rect.fromLTRB(3, 10, 21, 21.5), _fill);
  }

  Path _heart() => Path()
    ..moveTo(12, 20.5)
    ..cubicTo(12, 20.5, 4, 15.7, 4, 9.9)
    ..arcToPoint(const Offset(12, 7.2), radius: const Radius.circular(4.5))
    ..arcToPoint(const Offset(20, 9.9), radius: const Radius.circular(4.5))
    ..cubicTo(20, 15.7, 12, 20.5, 12, 20.5)
    ..close();

  void _draw(Canvas c) {
    switch (glyph) {
      case LpGlyph.home:
        // A record on the turntable, with the tonearm.
        _circle(c, 11, 13, 8.5, _fill);
        _circle(c, 11, 13, 6, _groove);
        _circle(c, 11, 13, 3, _red);
        _circle(c, 11, 13, 0.8, _cut());
        c.drawPath(
          Path()
            ..moveTo(20.5, 3.5)
            ..lineTo(20.5, 10.5)
            ..lineTo(16.5, 15),
          _line(),
        );
      case LpGlyph.library:
        // A crate of records.
        for (final (x, top) in [(6.0, 5.5), (9.5, 4.0), (13.0, 5.0), (16.5, 6.5)]) {
          c.drawLine(Offset(x, 12), Offset(x, top), _line());
        }
        c.drawRRect(RRect.fromLTRBR(3, 11, 21, 20.5, const Radius.circular(1.5)), _fill);
        _circle(c, 12, 15.7, 2.2, _red);
      case LpGlyph.playlists:
        // A record playing, with its sound.
        _circle(c, 9, 12, 7, _fill);
        _circle(c, 9, 12, 4.6, _groove);
        _circle(c, 9, 12, 2.6, _red);
        _circle(c, 9, 12, 0.7, _cut());
        c.drawPath(
          Path()
            ..moveTo(15.5, 6.5)
            ..arcToPoint(const Offset(15.5, 17.5), radius: const Radius.circular(7)),
          _line(),
        );
        c.drawPath(
          Path()
            ..moveTo(18.5, 4.5)
            ..arcToPoint(const Offset(18.5, 19.5), radius: const Radius.circular(10)),
          _line(),
        );
      case LpGlyph.search:
        // A magnifier whose lens is a record.
        _circle(c, 10, 10, 7, _fill);
        _circle(c, 10, 10, 4.8, _groove);
        _circle(c, 10, 10, 2.5, _red);
        c.drawLine(const Offset(15, 15), const Offset(20.5, 20.5), _line(2.2));
      case LpGlyph.like:
        c.drawPath(_heart(), _line());
        _circle(c, 12, 12.4, 1.4, _fill);
      case LpGlyph.liked:
        c.drawPath(_heart(), _fill);
        _circle(c, 12, 12.4, 2.6, _red);
        _circle(c, 12, 12.4, 0.7, _cut());
      case LpGlyph.play || LpGlyph.pause:
        // A white record with the red label, the play/pause mark on it.
        _circle(c, 12, 12, 10.5, _fill);
        _circle(c, 12, 12, 8.6, _groove);
        _circle(c, 12, 12, 6, _red);
        final mark = Paint()..color = _mark;
        if (glyph == LpGlyph.play) {
          c.drawPath(
            Path()
              ..moveTo(10.6, 9.2)
              ..lineTo(10.6, 14.8)
              ..lineTo(15.2, 12)
              ..close(),
            mark,
          );
        } else {
          final bar = RRect.fromLTRBR(0, 0, 1.5, 5.4, const Radius.circular(0.5));
          c.drawRRect(bar.shift(const Offset(9.9, 9.3)), mark);
          c.drawRRect(bar.shift(const Offset(12.6, 9.3)), mark);
        }
      case LpGlyph.download:
        // A record going into its sleeve.
        _sleeved(c);
        c.drawLine(const Offset(12, 12.6), const Offset(12, 18), _cut(1.8));
        c.drawPath(
          Path()
            ..moveTo(9.4, 15.6)
            ..lineTo(12, 18.2)
            ..lineTo(14.6, 15.6),
          _cut(1.8),
        );
      case LpGlyph.upload:
        // A record added to the collection.
        _sleeved(c);
        c.drawLine(const Offset(12, 12.8), const Offset(12, 18.8), _cut(1.8));
        c.drawLine(const Offset(9, 15.8), const Offset(15, 15.8), _cut(1.8));
      case LpGlyph.shuffle:
        // Two arrows crossing behind a record.
        for (final up in [false, true]) {
          double y(double v) => up ? 24 - v : v;
          c.drawPath(
            Path()
              ..moveTo(2.2, y(5.5))
              ..lineTo(4.5, y(5.5))
              ..cubicTo(11, y(5.5), 13, y(18.5), 19, y(18.5))
              ..lineTo(21.3, y(18.5))
              ..moveTo(18.8, y(15.9))
              ..lineTo(21.4, y(18.5))
              ..lineTo(18.8, y(21.1)),
            _line(1.9),
          );
        }
        _circle(c, 12, 12, 6.3, _cut());
        _record(c, 12, 12, 5);
      case LpGlyph.repeat || LpGlyph.repeatOne:
        // A groove going round, back to the start.
        c.drawPath(
          Path()
            ..moveTo(19.5, 12)
            ..arcToPoint(const Offset(15, 5.1), radius: const Radius.circular(7.5), largeArc: true),
          _line(),
        );
        c.drawPath(
          Path()
            ..moveTo(14, 2.8)
            ..lineTo(15.4, 5.2)
            ..lineTo(12.9, 6.5),
          _line(),
        );
        if (glyph == LpGlyph.repeat) {
          _record(c, 12, 12, 4.7);
        } else {
          // The "1" is cut out: it shows whatever the colour of the label.
          _circle(c, 12, 12, 4.9, _red);
          c.drawPath(
            Path()
              ..moveTo(10.7, 10.9)
              ..lineTo(12.3, 9.6)
              ..lineTo(12.3, 14.4),
            _cut(1.5),
          );
        }
      case LpGlyph.queue:
        // Records stacked, the next one on top.
        for (final (y, alpha) in [(16.5, 0.45), (12.0, 0.7)]) {
          c.drawOval(
            Rect.fromCenter(center: Offset(12, y), width: 16, height: 5.6),
            Paint()..color = color.withValues(alpha: color.a * alpha),
          );
        }
        c.drawOval(Rect.fromCenter(center: const Offset(12, 7.5), width: 16, height: 5.6), _fill);
        c.drawOval(Rect.fromCenter(center: const Offset(12, 7.5), width: 4.8, height: 1.8), _red);
      case LpGlyph.settings:
        // A record with the teeth of a cog (the knob is the sound's).
        for (var i = 0; i < 8; i++) {
          c
            ..save()
            ..translate(12, 12)
            ..rotate(math.pi / 4 * i);
          c.drawRect(const Rect.fromLTRB(-1.9, -11, 1.9, -6), _fill);
          c.restore();
        }
        _circle(c, 12, 12, 8.4, _fill);
        _circle(c, 12, 12, 5.9, _groove..strokeWidth = 0.8);
        _circle(c, 12, 12, 3.3, _red);
        _circle(c, 12, 12, 0.9, _cut());
    }
  }

  @override
  bool shouldRepaint(LpIconPainter old) =>
      old.glyph != glyph || old.color != color || old.label != label;
}
