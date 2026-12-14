import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';

import '../../core/theme.dart';
import 'wrapped_stats.dart';

/// Ink and paper of the recap: four inks on cream, like a printed poster.
abstract final class Inks {
  static const red = Color(0xFFE3122B);
  static const yellow = Color(0xFFFFD400);
  static const blue = Color(0xFF1238D6);
  static const black = Color(0xFF141210);
  static const paper = Color(0xFFF2E8D3);

  /// The white core of torn paper.
  static const torn = Color(0xFFFBF6EA);
}

/// The sheet every page is drawn on, in its own units; the screen shows all
/// of it and, on other shapes, more of the background around.
const pageWidth = 390.0;
const pageHeight = 844.0;

/// Where the backgrounds turn around.
const pageCentre = Offset(pageWidth / 2, 422);

// -- motion ----------------------------------------------------------------------

double phase(double t, double start, double duration) => ((t - start) / duration).clamp(0.0, 1.0);
double easeOut(double k) => 1 - math.pow(1 - k, 3).toDouble();
double easeIn(double k) => k * k * k;
double easeExpo(double k) => k >= 1 ? 1 : 1 - math.pow(2, -10 * k).toDouble();

/// Past the end and back: how things land.
double overshoot(double k) =>
    1 + 2.9 * math.pow(k - 1, 3).toDouble() + 1.9 * math.pow(k - 1, 2).toDouble();

/// 0 before [start], then landed.
double pop(double t, double start) => t < start ? 0 : overshoot(phase(t, start, 0.35));

/// 1 on the beat, then down to 0.
double beat(double t) => math.pow(1 - (t * 1.6) % 1, 3).toDouble();
double frac(double x) => x - x.floorToDouble();
double mix(double a, double b, double k) => a + (b - a) * k;

final _random = () {
  final r = math.Random(7);
  return List.generate(4096, (_) => r.nextDouble(), growable: false);
}();

/// A random number that is always the same for [i]: the tears do not move
/// from one frame to the next.
double noise(num i) => _random[i.floor() & 4095];

// -- shapes ----------------------------------------------------------------------

Paint fill(Color color) => Paint()
  ..color = color
  ..isAntiAlias = true;

void at(Canvas c, Offset p, double angle, double scale, VoidCallback draw) {
  c
    ..save()
    ..translate(p.dx, p.dy)
    ..rotate(angle)
    ..scale(math.max(scale, 1e-4));
  draw();
  c.restore();
}

/// A torn hole around the origin.
Path tornHole(double r, int seed, {double jag = 0.16}) {
  const n = 64;
  return Path()..addPolygon([
    for (var i = 0; i < n; i++)
      Offset.fromDirection(
        i / n * 2 * math.pi,
        r *
            (1 +
                (noise(seed + i) - 0.5) * jag +
                math.sin(i / n * 6 * math.pi + seed) * 0.06 +
                math.sin(i / n * 10 * math.pi + seed * 2) * 0.05),
      ),
  ], true);
}

/// A strip of paper stuck on the page, torn above and below.
void sticker(
  Canvas c,
  Offset p,
  Size size,
  double angle,
  double scale,
  Color paper,
  VoidCallback draw, {
  int seed = 3,
}) {
  if (scale <= 0) return;
  final w = size.width / 2, h = size.height / 2;
  at(c, p, angle, scale, () {
    c
      ..drawRect(
        Rect.fromLTRB(-w + 6, -h + 8, w + 6, h + 8),
        fill(Inks.black.withValues(alpha: 0.45)),
      )
      ..drawPath(
        Path()..addPolygon([
          for (var i = 0; i <= 12; i++) Offset(-w + size.width * i / 12, -h + noise(seed + i) * 5),
          for (var i = 0; i <= 12; i++)
            Offset(w - size.width * i / 12, h - noise(seed + i + 30) * 5),
        ], true),
        fill(paper),
      );
    draw();
  });
}

// -- letters ---------------------------------------------------------------------

/// The height of Anton's capitals, as a share of the font size.
const _cap = 1760 / 2048;
const _setAt = 100.0;

/// Type set once and drawn at any size: laying out a word costs far more
/// than drawing it.
class TypeCase {
  final _set = <(String, Color, String), TextPainter>{};

  TextPainter _painter(String text, Color color, String font) {
    if (_set.length > 700) clear();
    return _set[(text, color, font)] ??= TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          fontFamily: font,
          fontSize: _setAt,
          color: color,
          fontWeight: font == LpFonts.label ? FontWeight.w700 : FontWeight.w400,
        ),
      ),
      textDirection: TextDirection.ltr,
      maxLines: 1,
    )..layout();
  }

  /// How wide [text] is with capitals [height] high.
  double width(String text, double height) =>
      _painter(text, Inks.black, LpFonts.poster).width * height / (_setAt * _cap);

  /// Writes [text] with capitals [height] high, standing on [y] (or around
  /// it: [middle]). [width] stretches or squeezes it to that width, [max]
  /// only squeezes. Returns the width taken.
  double write(
    Canvas c,
    String text,
    double x,
    double y, {
    required double height,
    required Color color,
    double? width,
    double? max,
    TextAlign align = TextAlign.center,
    bool middle = false,
    String font = LpFonts.poster,
  }) {
    final p = _painter(text, color, font);
    if (p.width == 0) return 0;
    final sy = height / (_setAt * _cap);
    var sx = sy;
    if (width != null) {
      sx = width / p.width;
    } else if (max != null && p.width * sx > max) {
      sx = max / p.width;
    }
    final left = switch (align) {
      TextAlign.left => 0.0,
      TextAlign.right => -p.width,
      _ => -p.width / 2,
    };
    final baseline = p.computeDistanceToActualBaseline(TextBaseline.alphabetic);
    c
      ..save()
      ..translate(x, y)
      ..scale(sx, sy);
    p.paint(c, Offset(left, -baseline + (middle ? _setAt * _cap / 2 : 0)));
    c.restore();
    return p.width * sx;
  }

  /// Fills [box] with [text], on as many lines as keep the letters closest
  /// to their shape; never broken inside a word.
  void block(Canvas c, String text, Rect box, Color color, {int maxLines = 2, double gap = 9}) {
    final words = text.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
    if (words.isEmpty) return;
    List<String>? best;
    var bestOff = double.infinity;
    void attempt(List<String> lines) {
      final h = (box.height - gap * (lines.length - 1)) / lines.length;
      final off = lines
          .map((l) => math.log(box.width / math.max(1, width(l, h))).abs())
          .reduce(math.max);
      if (off < bestOff) {
        bestOff = off;
        best = lines;
      }
    }

    attempt([words.join(' ')]);
    if (maxLines > 1) {
      for (var i = 1; i < words.length; i++) {
        attempt([words.take(i).join(' '), words.skip(i).join(' ')]);
        if (maxLines < 3) continue;
        for (var j = i + 1; j < words.length; j++) {
          attempt([
            words.take(i).join(' '),
            words.sublist(i, j).join(' '),
            words.skip(j).join(' '),
          ]);
        }
      }
    }
    final lines = best!;
    final h = (box.height - gap * (lines.length - 1)) / lines.length;
    for (final (i, line) in lines.indexed) {
      write(
        c,
        line,
        box.center.dx,
        box.top + (h + gap) * i + h,
        height: h,
        // Short words are not pulled into slabs.
        width: math.min(box.width, width(line, h) * 1.6),
        color: color,
      );
    }
  }

  void clear() {
    for (final p in _set.values) {
      p.dispose();
    }
    _set.clear();
  }
}

// -- pictures --------------------------------------------------------------------

/// A cover as a grid of greys (0 black to 1 white), to be printed in dots.
@immutable
class Greys {
  const Greys(this.side, this.values);

  static const _side = 160;

  /// From RGBA pixels, [side] by [side], stretched to use all the range.
  factory Greys.fromRgba(Uint8List rgba, int side) {
    final v = Float32List(side * side);
    var low = 1.0, high = 0.0;
    for (var i = 0; i < v.length; i++) {
      v[i] = (rgba[i * 4] * 0.45 + rgba[i * 4 + 1] * 0.45 + rgba[i * 4 + 2] * 0.1) / 255;
      low = math.min(low, v[i]);
      high = math.max(high, v[i]);
    }
    final range = high - low < 0.02 ? 1.0 : high - low;
    for (var i = 0; i < v.length; i++) {
      v[i] = (v[i] - low) / range;
    }
    return Greys(side, v);
  }

  /// A record, for a song without a cover.
  factory Greys.record() {
    final v = Float32List(_side * _side);
    for (var y = 0; y < _side; y++) {
      for (var x = 0; x < _side; x++) {
        final d = Offset(x - _side / 2, y - _side / 2);
        final r = d.distance / _side;
        v[y * _side + x] = r > 0.44
            ? 1
            : r < 0.02
            ? 0
            : r < 0.16
            ? 0.75
            : 0.12 + 0.35 * math.pow(math.cos(d.direction * 2 - 0.8).abs(), 12);
      }
    }
    return Greys(_side, v);
  }

  final int side;
  final Float32List values;

  static Future<Greys> load(String? path) async {
    if (path == null) return Greys.record();
    try {
      final codec = await ui.instantiateImageCodec(
        await File(path).readAsBytes(),
        targetWidth: _side,
        targetHeight: _side,
      );
      final image = (await codec.getNextFrame()).image;
      final data = await image.toByteData();
      image.dispose();
      codec.dispose();
      if (data == null) return Greys.record();
      return Greys.fromRgba(data.buffer.asUint8List(), _side);
    } on Object catch (e) {
      debugPrint('Wrapped: cover not read: $e');
      return Greys.record();
    }
  }

  /// Prints the middle of the cover in [box], with dots [pitch] apart.
  void print(Canvas c, Rect box, double pitch, Color ink, Color paper) {
    c
      ..save()
      ..clipRect(box)
      ..drawRect(box, fill(paper));
    final scale = side / box.longestSide;
    final dots = fill(ink);
    for (var y = pitch / 2; y < box.height + pitch; y += pitch) {
      for (var x = pitch / 2; x < box.width + pitch; x += pitch) {
        final sx = ((x - box.width / 2) * scale + side / 2).floor().clamp(0, side - 1);
        final sy = ((y - box.height / 2) * scale + side / 2).floor().clamp(0, side - 1);
        final light = values[sy * side + sx];
        final r = math.sqrt(1 - math.pow(light, 0.75)) * pitch * 0.72;
        if (r > pitch * 0.07) c.drawCircle(box.topLeft + Offset(x, y), r, dots);
      }
    }
    c.restore();
  }
}

/// Everything printed once for a recap: the pages cut, bend and turn these
/// sheets, they do not draw them again at every frame.
class WrappedPress extends ChangeNotifier {
  WrappedPress(this.stats);

  final WrappedStats stats;
  final type = TypeCase();
  final _sheets = <String, ui.Image>{};
  bool _disposed = false;

  Greys artist = Greys.record();

  /// The faces of the top artists, the first one first.
  List<Greys> artists = const [];
  Greys album = Greys.record();

  /// How deep into the number each point of the minutes' page is.
  Float32List? _number;
  static const _numberStep = 3;
  static const _nw = pageWidth ~/ _numberStep, _nh = 284;

  /// [draw] printed on a sheet of [size], [density] pixels a unit; kept.
  ui.Image sheet(String name, Size size, void Function(Canvas c) draw, {double density = 2}) =>
      _sheets[name] ??= print(size, draw, density: density);

  static ui.Image print(Size size, void Function(Canvas c) draw, {double density = 2}) {
    final recorder = ui.PictureRecorder();
    final c = Canvas(recorder)..scale(density);
    draw(c);
    final picture = recorder.endRecording();
    final image = picture.toImageSync(
      (size.width * density).ceil(),
      (size.height * density).ceil(),
    );
    picture.dispose();
    return image;
  }

  /// Reads the covers and measures the number. The pages can be drawn
  /// before it ends: with a record in place of the covers.
  Future<void> load(String Function(String path) absolute) async {
    String? cover(String? path) => path == null ? null : absolute(path);
    final number = _measureNumber();
    final covers = await Future.wait([
      Greys.load(cover(stats.topAlbums.firstOrNull?.song?.coverPath)),
      for (final a in stats.topArtists) Greys.load(cover(a.song?.coverPath)),
    ]);
    await number;
    if (_disposed) return;
    album = covers[0];
    artists = covers.sublist(1);
    artist = artists.firstOrNull ?? artist;
    _clear();
    notifyListeners();
  }

  Future<void> _measureNumber() async {
    final digits = '${stats.minutes}';
    // On two lines, as big as they get: "2046" is "20" over "46".
    final rows = digits.length < 4
        ? [digits]
        : [digits.substring(0, digits.length ~/ 2), digits.substring(digits.length ~/ 2)];
    final image = print(const Size(pageWidth, _nh * 3), density: 1 / _numberStep, (c) {
      c.saveLayer(null, Paint()..imageFilter = ui.ImageFilter.blur(sigmaX: 4.5, sigmaY: 4.5));
      for (final (i, row) in rows.indexed) {
        type.write(
          c,
          row,
          pageWidth / 2,
          rows.length == 1 ? 540 : 392 + i * 294,
          height: 262,
          width: math.min(336, type.width(row, 262) * 1.6),
          color: const Color(0xFFFFFFFF),
        );
      }
      c.restore();
    });
    final data = await image.toByteData();
    image.dispose();
    if (data == null) return;
    final rgba = data.buffer.asUint8List();
    _number = Float32List.fromList([for (var i = 0; i < _nw * _nh; i++) rgba[i * 4 + 3] / 255]);
  }

  double number(double x, double y) {
    final n = _number;
    if (n == null || x < 0 || y < 0) return 0;
    final i = x ~/ _numberStep, j = y ~/ _numberStep;
    return i >= _nw || j >= _nh ? 0 : n[j * _nw + i];
  }

  void _clear() {
    for (final image in _sheets.values) {
      image.dispose();
    }
    _sheets.clear();
  }

  @override
  void dispose() {
    _disposed = true;
    _clear();
    type.clear();
    super.dispose();
  }
}
