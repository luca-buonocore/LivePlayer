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
        _circle(c, 12, 8, 5, _red);
        c.drawRect(const Rect.fromLTRB(4, 8, 20, 20), _fill);
        c.drawLine(const Offset(12, 11), const Offset(12, 17), _cut(1.8));
        c.drawPath(
          Path()
            ..moveTo(9.5, 14.5)
            ..lineTo(12, 17)
            ..lineTo(14.5, 14.5),
          _cut(1.8),
        );
      case LpGlyph.upload:
        // A record added to the sleeves: the pair of the download.
        _circle(c, 12, 8, 5, _red);
        c.drawRect(const Rect.fromLTRB(4, 8, 20, 20), _fill);
        c.drawLine(const Offset(12, 11), const Offset(12, 17), _cut(1.8));
        c.drawLine(const Offset(9, 14), const Offset(15, 14), _cut(1.8));
      case LpGlyph.shuffle:
        // Two arrows crossing: read at a glance, even small and switched off.
        c.drawPath(
          Path()
            ..moveTo(3, 17)
            ..lineTo(5.5, 17)
            ..cubicTo(11, 17, 12, 7, 17.5, 7)
            ..lineTo(20.5, 7)
            ..moveTo(17.8, 4.2)
            ..lineTo(20.6, 7)
            ..lineTo(17.8, 9.8),
          _line(2),
        );
        final under = Path()
          ..moveTo(3, 7)
          ..lineTo(5.5, 7)
          ..cubicTo(11, 7, 12, 17, 17.5, 17)
          ..lineTo(20.5, 17)
          ..moveTo(17.8, 14.2)
          ..lineTo(20.6, 17)
          ..lineTo(17.8, 19.8);
        c.drawPath(under, _line(2));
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
          _circle(c, 12, 12, 3, _red);
        } else {
          // The "1" is cut out: it shows whatever the colour of the label.
          _circle(c, 12, 12, 4.4, _red);
          c.drawPath(
            Path()
              ..moveTo(10.9, 10.9)
              ..lineTo(12.3, 9.8)
              ..lineTo(12.3, 14.2),
            _cut(1.4),
          );
        }
      case LpGlyph.queue:
        // A list: the record being played, then what comes next.
        _circle(c, 6.8, 7, 3.9, _fill);
        _circle(c, 6.8, 7, 1.6, _red);
        c.drawLine(const Offset(14, 7), const Offset(20.8, 7), _line(2));
        c.drawLine(const Offset(3.9, 14), const Offset(20.8, 14), _line(2));
        c.drawLine(const Offset(3.9, 19), const Offset(20.8, 19), _line(2));
      case LpGlyph.settings:
        // A cog whose hub is the label of a record (the knob is the sound's).
        for (var i = 0; i < 8; i++) {
          c
            ..save()
            ..translate(12, 12)
            ..rotate(math.pi / 4 * i);
          c.drawRect(const Rect.fromLTRB(-1.9, -10.2, 1.9, -6), _fill);
          c.restore();
        }
        _circle(c, 12, 12, 7.4, _fill);
        _circle(c, 12, 12, 4.4, _cut());
        _circle(c, 12, 12, 2.6, _red);
    }
  }

  @override
  bool shouldRepaint(LpIconPainter old) =>
      old.glyph != glyph || old.color != color || old.label != label;
}
