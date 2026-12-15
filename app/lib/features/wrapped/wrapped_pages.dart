import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

import '../../core/theme.dart';
import '../../data/db/database.dart' show Song;
import 'wrapped_press.dart';
import 'wrapped_stats.dart';

/// 1234567 → "1.234.567".
String thousands(int n) {
  final s = '$n';
  final out = StringBuffer();
  for (var i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) out.write('.');
    out.write(s[i]);
  }
  return out.toString();
}

/// What a page is drawn from.
@immutable
class Stage {
  const Stage({required this.t, required this.view, this.step = 0, double? stepT, this.touch})
    : stepT = stepT ?? t;

  /// Seconds since the page came up.
  final double t;

  /// What the screen shows, in the units of the page: at least the page.
  final Rect view;

  /// How much of the page was discovered ([PressPage.steps]), and the
  /// seconds since the last discovery.
  final int step;
  final double stepT;

  /// Where the finger (or the mouse) is.
  final Offset? touch;
}

/// One page of the recap: what it draws, the songs it can play, and what it
/// says to those who do not see it.
class PressPage {
  PressPage({
    required this.draw,
    String label = '',
    List<Song?> songs = const [],
    this.steps = 0,
    this.follows = false,
    String Function(int step)? labelAt,
    List<Song?> Function(int step)? songsAt,
  }) : labelAt = labelAt ?? ((_) => label),
       songsAt = songsAt ?? ((_) => songs);

  final void Function(Canvas c, Stage g) draw;
  final String Function(int step) labelAt;
  final List<Song?> Function(int step) songsAt;

  /// The taps that discover something here, before the next page.
  final int steps;

  /// The drawing follows the finger: a slow swipe does not turn the page.
  final bool follows;
}

/// "La rotativa": the year as a printing press would tell it. Posters torn
/// one after the other, the front page, rollers, grooves of ink.
class WrappedPages {
  WrappedPages(this.press) : s = press.stats;

  final WrappedPress press;
  final WrappedStats s;

  TypeCase get _type => press.type;

  List<PressPage> build() {
    final top = [for (final t in s.topSongs) t.song];
    final first = s.topArtists.firstOrNull;
    final album = s.topAlbums.firstOrNull;
    final day = '${s.recordDay.day} ${monthNames[s.recordDay.month]}';
    return [
      PressPage(
        draw: (c, g) => _intro(c, g.t, g.view),
        label: 'Il tuo ${s.year}',
        // The first place is kept for its own page.
        songs: [...top.skip(1), ...top.take(1)],
      ),
      PressPage(draw: _minutes, follows: true, label: '${thousands(s.minutes)} minuti di musica'),
      if (s.topArtists.length > 1)
        PressPage(
          draw: _podium,
          steps: s.topArtists.length,
          labelAt: (step) => [
            'I tuoi artisti:',
            for (final (i, a) in s.topArtists.indexed)
              if (i >= s.topArtists.length - step)
                '${i + 1}, ${a.name}, ${thousands(a.ms ~/ 60000)} minuti',
          ].join(' '),
          songsAt: (step) => step == 0 ? const [] : [s.topArtists[s.topArtists.length - step].song],
        ),
      if (first != null)
        PressPage(
          draw: (c, g) => _artist(c, g.t, g.view),
          label: 'Il tuo artista: ${first.name}, ${thousands(first.ms ~/ 60000)} minuti',
          songs: [first.song],
        ),
      PressPage(
        draw: _songs,
        steps: s.topSongs.length,
        labelAt: (step) => [
          'Le tue canzoni:',
          for (final (i, t) in s.topSongs.indexed)
            if (i >= s.topSongs.length - step) '${i + 1}, ${t.title}, ${t.plays} ascolti',
        ].join(' '),
        songsAt: (step) => step == 0 ? const [] : [top[top.length - step]],
      ),
      if (album != null)
        PressPage(
          draw: _album,
          follows: true,
          label: "L'album dell'anno: ${album.name}, ${thousands(album.plays)} ascolti",
          songs: [album.song],
        ),
      PressPage(
        draw: (c, g) => _hours(c, g.t, g.view),
        label:
            'Ascolti di più alle $_peak. Giorno record: $day, '
            '${thousands(s.recordDayMs ~/ 60000)} minuti',
        songs: top.skip(2).toList(),
      ),
      PressPage(
        draw: (c, g) => _artists(c, g.t, g.view),
        label: '${s.artistCount} artisti',
        songs: [for (final n in s.newSongs) n.song],
      ),
      PressPage(
        draw: (c, g) => _finale(c, g.t, g.view),
        label: 'Il tuo ${s.year} in prima pagina',
        songs: top,
      ),
    ];
  }

  // -- shared ------------------------------------------------------------------------

  static String _up(String text) => text.toUpperCase();
  static String _hh(int h) => '$h'.padLeft(2, '0');

  int get _peak {
    var best = 0;
    for (var h = 1; h < s.hourMs.length; h++) {
      if (s.hourMs[h] > s.hourMs[best]) best = h;
    }
    return best;
  }

  List<String> get _names => s.artistNames.isNotEmpty
      ? s.artistNames
      : s.topArtists.isNotEmpty
      ? [for (final a in s.topArtists) a.name]
      : const ['LivePlayer'];

  /// From the centre to the farthest corner of what is seen.
  static double _reach(Rect view) => [
    view.topLeft,
    view.topRight,
    view.bottomLeft,
    view.bottomRight,
  ].map((p) => (p - pageCentre).distance).reduce(math.max);

  /// The grain of cheap paper, over everything.
  void _grain(Canvas c, Rect view) {
    final tile = press.sheet('grain', const Size(300, 300), density: 1.5, (c) {
      c.drawRect(const Rect.fromLTWH(0, 0, 300, 300), fill(const Color(0xFFFFFFFF)));
      for (var i = 0; i < 1100; i++) {
        c.drawRect(
          Rect.fromLTWH(
            noise(i) * 300,
            noise(i + 999) * 300,
            1 + noise(i + 5) * 1.5,
            1 + noise(i + 7) * 1.5,
          ),
          fill(const Color(0xFF3C280A).withValues(alpha: noise(i + 3) * 0.16)),
        );
      }
    });
    c.drawRect(
      view,
      Paint()
        ..blendMode = BlendMode.multiply
        ..shader = ui.ImageShader(
          tile,
          TileMode.repeated,
          TileMode.repeated,
          Matrix4.diagonal3Values(1 / 1.5, 1 / 1.5, 1).storage,
        ),
    );
  }

  /// A line of news running along the bottom.
  void _tape(Canvas c, double t, Rect view, List<String> news, Color paper, Color ink) {
    const top = 796.0, height = 48.0;
    c.drawRect(Rect.fromLTRB(view.left, top, view.right, view.bottom), fill(paper));
    const cap = 23.0, gap = 18.0, dot = 9.0;
    final lines = [for (final n in news) _up(n)];
    final round = lines.fold(0.0, (sum, l) => sum + _type.width(l, cap) + gap * 2 + dot);
    for (var x = view.left - (t * 70) % round; x < view.right; x += round) {
      var at = x;
      for (final line in lines) {
        at += _type.write(
          c,
          line,
          at,
          top + height / 2,
          height: cap,
          color: ink,
          align: TextAlign.left,
          middle: true,
        );
        c.drawRect(
          Rect.fromCenter(
            center: Offset(at + gap + dot / 2, top + height / 2),
            width: dot,
            height: dot,
          ),
          fill(ink),
        );
        at += gap * 2 + dot;
      }
    }
  }

  static const _newsSide = 1100.0;

  /// Columns of small print: the paper the rings are cut from.
  ui.Image get _news => press.sheet('news', const Size.square(_newsSide), density: 1.3, (c) {
    c.drawRect(const Rect.fromLTWH(0, 0, _newsSide, _newsSide), fill(Inks.paper));
    var i = 0;
    for (var x = 10.0; x < _newsSide; x += 136) {
      for (var y = 10.0; y < _newsSide;) {
        final r = noise(i++);
        if (r > 0.86) {
          press.artist.print(c, Rect.fromLTWH(x, y, 126, 70), 5, Inks.black, Inks.paper);
          y += 80;
        } else if (r > 0.62) {
          _type.write(
            c,
            _up(_names[i % math.min(12, _names.length)]),
            x + 63,
            y + 26,
            height: 20,
            width: 124,
            color: r > 0.78 ? Inks.red : Inks.black,
          );
          y += 34;
        } else {
          for (var l = 0; l < 5; l++) {
            c.drawRect(
              Rect.fromLTWH(x, y + l * 8, l == 4 ? 60 + noise(i + l) * 50 : 126, 3.4),
              fill(const Color(0xFF6D6455)),
            );
          }
          y += 46;
        }
      }
    }
  });

  /// Rings of newspaper, each turning against the next.
  void _turningNews(Canvas c, double t, Rect view, {bool inked = true}) {
    final news = _news;
    const step = 54.0;
    c
      ..save()
      ..translate(pageCentre.dx, pageCentre.dy);
    for (var i = ((_reach(view) - 64) / step).ceil(); i >= 0; i--) {
      final r = 64 + i * step;
      final disc = Rect.fromCircle(center: Offset.zero, radius: r);
      c
        ..save()
        ..clipPath(Path()..addOval(disc))
        ..rotate((i.isOdd ? 1 : -1) * t * (0.22 + 0.03 * math.min(i, 9)) + i);
      // On a wide window the sheet is not enough: bigger, then.
      final half = math.max(_newsSide / 2, r);
      c
        ..drawImageRect(
          news,
          Offset.zero & Size(news.width.toDouble(), news.height.toDouble()),
          Rect.fromLTRB(-half, -half, half, half),
          Paint()..filterQuality = FilterQuality.low,
        )
        ..restore();
      if (inked && i % 3 == 0) {
        c.drawOval(
          disc,
          Paint()
            ..color = i.isOdd ? Inks.yellow : Inks.red
            ..blendMode = BlendMode.multiply,
        );
      }
      c.drawCircle(
        Offset.zero,
        r,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 4
          ..color = Inks.black,
      );
    }
    c.restore();
  }

  // -- 1: the posters -------------------------------------------------------------------

  static const _posterSide = 1500.0;
  static const _posterHole = 188.0;

  ui.Image _poster(int i) {
    final (paper, ink, text) = [
      (Inks.red, Inks.yellow, '${s.year}'),
      (Inks.paper, Inks.black, 'EDIZIONE STRAORDINARIA'),
      (Inks.yellow, Inks.red, 'TUTTA LA TUA MUSICA'),
      (Inks.black, Inks.paper, _up(_names.first)),
      (Inks.blue, Inks.yellow, '${thousands(s.minutes)} MINUTI'),
      (Inks.paper, Inks.red, _up(s.topAlbums.firstOrNull?.name ?? 'LIVEPLAYER')),
    ][i];
    return press.sheet('poster$i', const Size.square(_posterSide), density: 0.8, (c) {
      const half = _posterSide / 2;
      c.translate(half, half);
      c.drawRect(const Rect.fromLTRB(-half, -half, half, half), fill(paper));
      final h = i.isOdd ? 64.0 : 92.0;
      final w = _type.width('$text  ', h);
      var row = 0;
      for (var y = -half; y < half; y += h * 1.28) {
        for (var x = -half - (row.isOdd ? w * 0.45 : 0); x < half; x += w) {
          _type.write(c, text, x, y + h, height: h, color: ink, align: TextAlign.left);
        }
        row++;
      }
      c
        ..drawPath(tornHole(_posterHole, i * 40), Paint()..blendMode = BlendMode.clear)
        ..drawPath(
          tornHole(_posterHole + 8, i * 40),
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeJoin = StrokeJoin.round
            ..strokeWidth = 17
            ..color = Inks.torn,
        )
        ..drawPath(
          tornHole(_posterHole - 2, i * 40),
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 3
            ..color = const Color(0x59000000),
        );
    });
  }

  /// Through the wall: posters torn open one inside the other, without end.
  void _intro(Canvas c, double t, Rect view) {
    c.drawRect(view, fill(Inks.black));
    final time = (t + 3) * 0.55, f = frac(time), b = time.floor();
    final reach = _reach(view);
    final from = (math.log(reach / (_posterHole * 0.8)) / math.log(1.75) + 4.2).ceil();
    for (var i = 0; i <= from; i++) {
      final z = math.pow(1.75, i + f - 4.2).toDouble();
      // Already past the edges of the screen, hole and all.
      if (_posterHole * 0.8 * z > reach) continue;
      final turn = math.sin((i - b) * 2.1) * 0.5 + (i + f) * 0.09 * ((i - b).isOdd ? 1 : -1);
      final poster = _poster((i - b) % 6);
      at(c, pageCentre, turn, z, () {
        c.drawImageRect(
          poster,
          Offset.zero & Size(poster.width.toDouble(), poster.height.toDouble()),
          Rect.fromCircle(center: Offset.zero, radius: _posterSide / 2),
          Paint()..filterQuality = FilterQuality.medium,
        );
      });
    }
    _grain(c, view);
    sticker(c, const Offset(195, 384), const Size(250, 74), -0.06, pop(t, 0.2), Inks.black, () {
      _type.write(c, 'IL TUO', 0, 0, height: 46, width: 200, color: Inks.paper, middle: true);
    });
    sticker(
      c,
      const Offset(195, 484),
      const Size(330, 150),
      -0.06,
      pop(t, 0.45) * (1 + beat(t) * 0.035),
      Inks.yellow,
      () =>
          _type.write(c, '${s.year}', 0, 0, height: 116, width: 296, color: Inks.red, middle: true),
      seed: 60,
    );
  }

  // -- 2: the minutes --------------------------------------------------------------------

  /// Lines of ink that swell where the number is.
  void _minutes(Canvas c, Stage g) {
    final Stage(:t, :view, :touch) = g;
    c.drawRect(view, fill(Inks.paper));
    final swell = easeOut(phase(t, 0.2, 1.1)) * (1 + beat(t) * 0.1);
    double wave(double x, double y) =>
        math.sin(x * 0.018 + t * 1.7 + y * 0.012) * 7 +
        math.sin(x * 0.031 - t * 1.1 + y * 0.02) * 4;
    final red = fill(Inks.red), black = fill(Inks.black);
    final rows = <List<double>>[];
    final xs = <double>[
      for (var x = view.left - 14; x < -6; x += 14) x,
      for (var x = -6.0; x <= pageWidth + 6; x += 6) x,
      for (var x = pageWidth + 18; x < view.right + 14; x += 14) x,
    ];
    final ys = [for (var y = (view.top / 10).floor() * 10.0 - 10; y < view.bottom + 30; y += 10) y];
    for (final y in ys) {
      rows.add([
        for (final x in xs)
          math.max(
            press.number(x, y) * swell,
            touch == null
                ? 0
                : 0.95 * math.exp(-(Offset(x, y) - touch).distanceSquared / (46 * 46)),
          ),
      ]);
    }
    // First the red, a little off, like a bad print.
    for (final (j, y) in ys.indexed) {
      final row = rows[j];
      if (!row.any((v) => v > 0.08)) continue;
      final up = <Offset>[], down = <Offset>[];
      for (final (i, x) in xs.indexed) {
        if (x < -6 || x > pageWidth + 6) continue;
        final v = row[i], line = y + wave(x, y) - v * 17 + 5, w = v > 0.08 ? v * 4.1 : 0.0;
        up.add(Offset(x + 7, line - w));
        down.add(Offset(x + 7, line + w));
      }
      c.drawPath(Path()..addPolygon([...up, ...down.reversed], true), red);
    }
    for (final (j, y) in ys.indexed) {
      final row = rows[j];
      final up = <Offset>[], down = <Offset>[];
      for (final (i, x) in xs.indexed) {
        final v = row[i], line = y + wave(x, y) - v * 17, w = 1.1 + v * 3.5;
        up.add(Offset(x, line - w));
        down.add(Offset(x, line + w));
      }
      c.drawPath(Path()..addPolygon([...up, ...down.reversed], true), black);
    }
    _grain(c, view);
    sticker(c, const Offset(195, 742), const Size(350, 62), -0.03, pop(t, 1), Inks.red, () {
      _type.write(
        c,
        '${thousands(s.minutes)} MINUTI DI MUSICA',
        0,
        0,
        height: 32,
        max: 320,
        color: Inks.paper,
        middle: true,
      );
    });
    _tape(
      c,
      t,
      view,
      [
        'Esaurite le scorte di silenzio',
        '${thousands(s.plays)} ascolti',
        if (s.hourMs.isNotEmpty) 'Alle ${_hh(_peak)} il picco di ascolti',
      ],
      Inks.black,
      Inks.yellow,
    );
  }

  // -- 3: the top artists --------------------------------------------------------------------

  static const _podiumInks = [
    (Inks.yellow, Inks.black, Inks.red),
    (Inks.paper, Inks.black, Inks.red),
    (Inks.red, Inks.paper, Inks.yellow),
    (Inks.black, Inks.yellow, Inks.paper),
    (Inks.paper, Inks.red, Inks.black),
  ];
  static const _podiumSize = Size(330, 560);

  ui.Image _podiumPoster(int i) => press.sheet('podium$i', _podiumSize, density: 3, (c) {
    final artist = s.topArtists[i];
    final (paper, ink, accent) = _podiumInks[i % _podiumInks.length];
    c.drawRect(Offset.zero & _podiumSize, fill(paper));
    final face = i < press.artists.length ? press.artists[i] : press.artist;
    face.print(c, const Rect.fromLTWH(14, 14, 302, 302), 4.2, ink, paper);
    // The place, over a corner of the picture.
    c.drawRect(const Rect.fromLTWH(14, 206, 108, 110), fill(accent));
    final minutes = artist.ms ~/ 60000;
    _type
      ..write(c, '${i + 1}', 68, 302, height: 82, max: 92, color: paper)
      ..block(c, _up(artist.name), const Rect.fromLTRB(14, 334, 316, 474), ink, maxLines: 3)
      ..write(
        c,
        '${thousands(minutes)} ${minutes == 1 ? 'MINUTO' : 'MINUTI'}',
        14,
        536,
        height: 40,
        max: 302,
        color: accent,
        align: TextAlign.left,
      );
  });

  /// A wall where each tap slaps a poster over the others, from the last
  /// place to the first.
  void _podium(Canvas c, Stage g) {
    final Stage(:t, :view, :step, :stepT) = g;
    final n = s.topArtists.length;
    final won = step >= n;
    const land = 0.3;
    c.drawRect(view, fill(Inks.blue));
    final jolt = step == 0 ? Offset.zero : _jolt(stepT - land, won ? 20 : 11);
    c
      ..save()
      ..translate(jolt.dx, jolt.dy);
    // The wall: the places, over and over.
    const cap = 92.0;
    final wall = 'TOP $n   ';
    final w = _type.width(wall, cap);
    var row = 0;
    for (var y = view.top - 20; y < view.bottom + cap * 1.3; y += cap * 1.3, row++) {
      final shift = frac(t * 0.09 * (row.isOdd ? 1 : -1) + row * 0.37) * w;
      for (var x = view.left - w + shift - 20; x < view.right + 20; x += w) {
        _type.write(
          c,
          wall,
          x,
          y,
          height: cap,
          color: row.isOdd ? const Color(0xFF2C50EC) : const Color(0xFF0E2DB0),
          align: TextAlign.left,
        );
      }
    }
    if (step == 0) {
      sticker(c, const Offset(195, 330), const Size(300, 86), -0.05, pop(t, 0.15), Inks.black, () {
        _type.write(c, 'I TUOI', 0, 0, height: 54, width: 220, color: Inks.paper, middle: true);
      });
      sticker(
        c,
        const Offset(195, 452),
        const Size(350, 140),
        -0.05,
        pop(t, 0.35),
        Inks.yellow,
        () =>
            _type.write(c, 'ARTISTI', 0, 0, height: 104, width: 316, color: Inks.red, middle: true),
        seed: 60,
      );
    }
    for (var k = 1; k <= step; k++) {
      final i = n - k;
      final poster = _podiumPoster(i);
      final e = k < step ? 1.0 : easeIn(phase(stepT, 0, land));
      final first = i == 0;
      final angle = first ? -0.025 : (noise(k * 7) - 0.5) * 0.3;
      final place = first
          ? const Offset(195, 418)
          : Offset(195 + (noise(k * 11) - 0.5) * 40, 410 + (noise(k * 13) - 0.5) * 50);
      final size = (first ? 1.07 * (1 + (k < step ? 0 : beat(t) * 0.012)) : 0.96);
      final box = Rect.fromCenter(
        center: Offset.zero,
        width: _podiumSize.width,
        height: _podiumSize.height,
      );
      // It comes from in front of the wall, with its shadow closing in.
      at(c, place, angle + (1 - e) * 0.5, size * mix(2.6, 1, e), () {
        final far = 10 + (1 - e) * 90;
        c
          ..drawRect(
            box.shift(Offset(far * 0.7, far)),
            fill(Inks.black.withValues(alpha: 0.45 * e)),
          )
          ..drawImageRect(
            poster,
            Offset.zero & Size(poster.width.toDouble(), poster.height.toDouble()),
            box,
            Paint()
              ..filterQuality = FilterQuality.medium
              ..color = Color.fromRGBO(0, 0, 0, math.min(1, e * 3 + 0.25)),
          );
      });
    }
    c.restore();
    _grain(c, view);
    if (won) {
      _shreds(c, stepT - land, const Offset(195, 640));
    } else {
      _discover(
        c,
        const Offset(195, 768),
        step == 0 ? t - 0.4 : stepT - land,
        'SCOPRI IL N°${n - step}',
        paper: Inks.red,
      );
    }
  }

  // -- 3: the artist ------------------------------------------------------------------------

  static const _front = Size(364, 740);

  void _masthead(Canvas c, double top, double w, String left, String right) {
    final l = -w / 2, r = w / 2;
    _type.write(c, 'LA PUNTINA', 0, top + 42, height: 42, width: w, color: Inks.red);
    c.drawRect(Rect.fromLTRB(l, top + 51, r, top + 54), fill(Inks.black));
    for (final (text, align, x) in [(left, TextAlign.left, l), (right, TextAlign.right, r)]) {
      _type.write(
        c,
        text,
        x,
        top + 68,
        height: 9,
        max: w * 0.54,
        color: Inks.black,
        align: align,
        font: LpFonts.label,
      );
    }
    c.drawRect(Rect.fromLTRB(l, top + 75, r, top + 77), fill(Inks.black));
  }

  ui.Image get _frontPage => press.sheet('front', _front, density: 3, (c) {
    final first = s.topArtists.first;
    final today = s.partial ? DateTime.now() : DateTime(s.year, 12, 31);
    c
      ..translate(182, 370)
      ..drawRect(const Rect.fromLTRB(-182, -370, 182, 370), fill(Inks.paper));
    _masthead(
      c,
      -350,
      336,
      'EDIZIONE STRAORDINARIA',
      '${today.day} ${_up(monthNames[today.month])} ${today.year}',
    );
    _type
      ..block(c, _up(first.name), const Rect.fromLTRB(-168, -261, 168, -155), Inks.black)
      ..write(c, 'MANIA', 0, -38, height: 106, width: 336, color: Inks.red);
    press.artist.print(c, const Rect.fromLTRB(-168, -26, 168, 230), 4, Inks.black, Inks.paper);
    c.drawRect(const Rect.fromLTRB(-168, 188, 100, 234), fill(Inks.red));
    _type.write(
      c,
      '${thousands(first.ms ~/ 60000)} MINUTI IN CUFFIA',
      -158,
      211,
      height: 19,
      max: 248,
      color: Inks.paper,
      align: TextAlign.left,
      middle: true,
    );
    final share = s.totalMs == 0 ? 0.0 : first.ms / s.totalMs;
    _type.write(
      c,
      share >= 0.5 ? 'PIÙ DI METÀ DEGLI ASCOLTI' : 'IL ${(share * 100).round()}% DEGLI ASCOLTI',
      -168,
      262,
      height: 18,
      max: 210,
      color: Inks.black,
      align: TextAlign.left,
    );
    // The ones after the first two, as small news; then plain print.
    final others = s.topArtists.skip(2).take(3).toList();
    var y = 270.0;
    for (final a in others) {
      c.drawRect(Rect.fromLTWH(-168, y, 210, 1.5), fill(const Color(0xFFB5AA92)));
      _type
        ..write(
          c,
          _up(a.name),
          -168,
          y + 20,
          height: 13,
          max: 160,
          color: Inks.black,
          align: TextAlign.left,
        )
        ..write(
          c,
          thousands(a.ms ~/ 60000),
          42,
          y + 20,
          height: 13,
          color: Inks.red,
          align: TextAlign.right,
        );
      y += 27;
    }
    for (; y < 350; y += 12) {
      c.drawRect(Rect.fromLTWH(-168, y + 4, y > 338 ? 120 : 210, 5), fill(const Color(0xFF8D8674)));
    }
    if (s.topArtists.length > 1) {
      final second = s.topArtists[1];
      c.drawRect(const Rect.fromLTRB(54, 246, 168, 358), fill(Inks.yellow));
      _type
        ..write(c, _up(second.name), 111, 272, height: 16, max: 100, color: Inks.black)
        ..write(c, 'SOLO', 111, 295, height: 14, color: Inks.red)
        ..write(
          c,
          thousands(second.ms ~/ 60000),
          111,
          348,
          height: 43,
          max: 100,
          color: Inks.black,
        );
    }
  });

  /// The front page, bending like wet paper, over turning newspapers.
  void _artist(Canvas c, double t, Rect view) {
    c.drawRect(view, fill(Inks.black));
    _turningNews(c, t, view);
    final k = easeExpo(phase(t, 0.1, 1));
    final page = _frontPage;
    final w = page.width.toDouble(), h = page.height.toDouble();
    const n = 123;
    final paint = Paint()..filterQuality = FilterQuality.medium;
    at(c, const Offset(195, 432), -0.03 - (1 - k) * 11, k, () {
      c.drawRect(
        const Rect.fromLTRB(-164, -322, 176, 346),
        fill(Inks.black.withValues(alpha: 0.45)),
      );
      for (var i = 0; i < n; i++) {
        final u = i / n;
        // Most of all around the headline.
        final head = math.exp(-math.pow((u - 0.27) / 0.17, 2));
        final dx = math.sin(u * 13 - t * 3) * (3 + head * 9);
        final half = 168 * (1 + math.sin(u * 9 + t * 2.2) * 0.035 * (head + 0.25));
        c.drawImageRect(
          page,
          Rect.fromLTWH(0, u * h, w, h / n),
          Rect.fromLTWH(dx - half, -336 + u * 672, half * 2, 672 / n + 0.7),
          paint,
        );
      }
    });
    _grain(c, view);
  }

  // -- 4: the songs -------------------------------------------------------------------------

  static const _songInks = [
    (Inks.red, Inks.paper, Inks.yellow),
    (Inks.paper, Inks.black, Inks.red),
    (Inks.yellow, Inks.black, Inks.red),
    (Inks.black, Inks.yellow, Inks.paper),
    (Inks.paper, Inks.red, Inks.red),
  ];

  ui.Image _songStrip(int i) => press.sheet('song$i', const Size(pageWidth, 150), density: 3, (c) {
    final (paper, ink, count) = _songInks[i % _songInks.length];
    final song = s.topSongs[i];
    c.drawRect(const Rect.fromLTWH(0, 0, pageWidth, 150), fill(paper));
    final w = _type.write(
      c,
      '${song.plays}',
      374,
      118,
      height: 84,
      max: 84,
      color: count,
      align: TextAlign.right,
    );
    _type.block(
      c,
      _up(song.title),
      Rect.fromLTRB(16, 34, 374 - math.max(w, 60) - 14, 118),
      ink,
      gap: 7,
    );
    c
      ..drawRect(const Rect.fromLTWH(0, 0, pageWidth, 3.5), fill(ink))
      ..drawRect(const Rect.fromLTWH(0, 146.5, pageWidth, 3.5), fill(ink));
  });

  /// A roller still to be discovered.
  ui.Image _blankStrip(int i) =>
      press.sheet('blank$i', const Size(pageWidth, 150), density: 2, (c) {
        final (paper, ink, count) = _songInks[i % _songInks.length];
        c.drawRect(const Rect.fromLTWH(0, 0, pageWidth, 150), fill(paper));
        for (var j = 0; j < 3; j++) {
          _type.write(c, '?', 92.0 + j * 62, 118, height: 84, color: ink);
        }
        _type.write(c, '${i + 1}', 374, 118, height: 84, color: count, align: TextAlign.right);
        c
          ..drawRect(const Rect.fromLTWH(0, 0, pageWidth, 3.5), fill(ink))
          ..drawRect(const Rect.fromLTWH(0, 146.5, pageWidth, 3.5), fill(ink));
      });

  /// Shreds of paper thrown up from [from].
  void _shreds(Canvas c, double t, Offset from) {
    if (t <= 0 || t > 2.6) return;
    const inks = [Inks.red, Inks.yellow, Inks.blue, Inks.paper, Inks.black];
    for (var i = 0; i < 110; i++) {
      final angle = -math.pi / 2 + (noise(i * 3) - 0.5) * 2.6;
      final speed = 320 + noise(i * 3 + 1) * 620;
      final p =
          from +
          Offset.fromDirection(angle, speed * t * math.exp(-t * 0.7)) +
          Offset(math.sin(t * 5 + i) * 10, 520 * t * t);
      final size = 7 + noise(i * 3 + 2) * 15;
      at(c, p, t * (noise(i) - 0.5) * 16, 1, () {
        c.drawRect(
          Rect.fromCenter(
            center: Offset.zero,
            width: size,
            height: size * 0.6 * math.cos(t * 9 + i).abs() + 1,
          ),
          fill(inks[i % inks.length]),
        );
      });
    }
  }

  /// The jolt of something landing [t] seconds ago.
  static Offset _jolt(double t, double strength) => t <= 0 || t > 0.5
      ? Offset.zero
      : Offset(math.sin(t * 90), math.cos(t * 77)) * strength * math.pow(1 - t / 0.5, 2).toDouble();

  /// What to tap for: the sticker that pulses.
  void _discover(Canvas c, Offset p, double t, String text, {Color paper = Inks.blue}) => sticker(
    c,
    p,
    Size(_type.width(text, 25) + 34, 48),
    -0.04,
    pop(t, 0.5) * (1 + beat(t) * 0.07),
    paper,
    () => _type.write(c, text, 0, 0, height: 25, color: Inks.paper, middle: true),
    seed: 21,
  );

  /// The rollers of the press: each tap stops one on its song, from the
  /// last place to the first.
  void _songs(Canvas c, Stage g) {
    final Stage(:t, :view, :step, :stepT) = g;
    c.drawRect(view, fill(Inks.black));
    final n = s.topSongs.length;
    final won = step >= n;
    const stop = 0.95;
    final jolt = step == 0 ? Offset.zero : _jolt(stepT - stop, won ? 13 : 6);
    c
      ..save()
      ..translate(jolt.dx, jolt.dy);
    _type.write(c, 'IN ROTAZIONE', 195, 102, height: 40, width: 350, color: Inks.paper);
    final pitch = math.min(230.0, 685 / math.max(1, n));
    final top = 118 + (685 - pitch * n) / 2;
    const slices = 34, turn = 1.32;
    final paint = Paint()..filterQuality = FilterQuality.medium;
    for (var i = 0; i < n; i++) {
      final blank = _blankStrip(i), song = _songStrip(i);
      final known = i >= n - step, last = i == n - step;
      final pos = !known
          ? t * (0.5 + i * 0.07)
          : last
          ? (1 - easeOut(phase(stepT, 0, stop))) * 7
          : 0.0;
      for (var j = 0; j < slices; j++) {
        final a0 = (j / slices - 0.5) * math.pi, a1 = ((j + 1) / slices - 0.5) * math.pi;
        final y0 = top + i * pitch + (math.sin(a0) * 0.5 + 0.5) * (pitch - 8);
        final y1 = top + i * pitch + (math.sin(a1) * 0.5 + 0.5) * (pitch - 8);
        final u = a0 / math.pi * turn + 0.5 + pos * (i.isOdd ? 1 : -1);
        final v = frac(u);
        final strip = known && (u.floor()).abs() <= 1 ? song : blank;
        final w = strip.width.toDouble(), h = strip.height.toDouble();
        final slice = h * turn / slices;
        final sy = math.min(h - slice, v * h);
        final row = Rect.fromLTRB(0, y0, pageWidth, y1 + 0.8);
        // Wider than the page: the paper goes on.
        final wide = Rect.fromLTRB(view.left, row.top, view.right, row.bottom);
        if (view.width > pageWidth + 1) {
          c.drawImageRect(strip, Rect.fromLTWH(1, sy, 4, slice), wide, paint);
        }
        c
          ..drawImageRect(strip, Rect.fromLTWH(0, sy, w, slice), row, paint)
          ..drawRect(
            wide,
            fill(
              Inks.black.withValues(
                alpha: 0.8 * math.pow(1 - math.cos((a0 + a1) / 2), 1.5).clamp(0.0, 1.0),
              ),
            ),
          );
      }
    }
    c.restore();
    _grain(c, view);
    if (won) {
      _shreds(c, stepT - stop, Offset(195, top + pitch / 2));
    } else {
      final i = n - step - 1;
      _discover(
        c,
        Offset(195, top + (i + 0.5) * pitch),
        step == 0 ? t - 0.4 : stepT - stop,
        'SCOPRI LA N°${i + 1}',
      );
    }
  }

  // -- 5: the album -------------------------------------------------------------------------

  static const _tile = Size(60, 80);

  /// Four small posters of the album, side by side.
  ui.Image get _tiles => press.sheet('tiles', const Size(240, 80), density: 3, (c) {
    final name = _up(s.topAlbums.first.name);
    for (final (i, (ink, paper)) in const [
      (Inks.red, Inks.yellow),
      (Inks.black, Inks.paper),
      (Inks.blue, Inks.yellow),
      (Inks.red, Inks.paper),
    ].indexed) {
      final box = Rect.fromLTWH(i * 60, 0, 60, 80);
      press.album.print(c, Rect.fromLTWH(i * 60, 0, 60, 68), 1.75, ink, paper);
      c.drawRect(Rect.fromLTRB(box.left, 67, box.right, 80), fill(ink));
      _type.write(c, name, box.center.dx, 73.5, height: 7.5, max: 54, color: paper, middle: true);
    }
  });

  /// A wall of the same poster, under a lens that wanders.
  void _album(Canvas c, Stage g) {
    final Stage(:t, :view, :touch) = g;
    c.drawRect(view, fill(Inks.black));
    final album = s.topAlbums.first;
    final tiles = _tiles;
    const w = 34.0, h = 46.0, radius = 215.0;
    final lens = touch ?? Offset(195 + math.sin(t * 0.8) * 105, 400 + math.sin(t * 1.15 + 1) * 190);
    final drift = (t * 9) % (w * 2);
    final grow = easeOut(phase(t, 0, 0.6));
    final placed = <(double, Offset, int)>[];
    for (var y = (view.top / h).floor() - 1; y * h < view.bottom + h; y++) {
      for (var x = (view.left / w).floor() - 2; x * w < view.right + w; x++) {
        final p = Offset(x * w + w / 2 + drift - w, y * h + h / 2);
        final d = p - lens;
        final u = d.distance / radius;
        var to = p;
        var scale = 1.0;
        if (u < 1) {
          final k = u == 0 ? 1.0 : mix(math.sin(u * math.pi / 2) / u, 1, u * u);
          to = lens + d * k;
          scale = mix(1.62, 0.62, math.pow(u, 2.2).toDouble());
        }
        placed.add((scale * grow, to, (x % 2) * 2 + y % 2));
      }
    }
    // The biggest over the others.
    placed.sort((a, b) => a.$1.compareTo(b.$1));
    const density = 3.0;
    final transforms = Float32List(placed.length * 4), rects = Float32List(placed.length * 4);
    for (final (i, (scale, p, tile)) in placed.indexed) {
      final k = scale * w / (_tile.width * density);
      transforms
        ..[i * 4] = k
        ..[i * 4 + 1] = 0
        ..[i * 4 + 2] = p.dx - scale * w / 2
        ..[i * 4 + 3] = p.dy - scale * h / 2;
      rects
        ..[i * 4] = tile * _tile.width * density
        ..[i * 4 + 1] = 0
        ..[i * 4 + 2] = (tile + 1) * _tile.width * density
        ..[i * 4 + 3] = _tile.height * density;
    }
    c.drawRawAtlas(
      tiles,
      transforms,
      rects,
      null,
      null,
      null,
      Paint()..filterQuality = FilterQuality.medium,
    );
    _grain(c, view);
    // A long title takes more lines, not thinner letters.
    final long = album.name.length > 16;
    sticker(
      c,
      Offset(195, long ? 622 : 640),
      Size(350, long ? 124 : 86),
      -0.05,
      pop(t, 0.5),
      Inks.black,
      () => _type.block(
        c,
        _up(album.name),
        long ? const Rect.fromLTRB(-158, -46, 158, 46) : const Rect.fromLTRB(-158, -28, 158, 28),
        Inks.yellow,
        maxLines: long ? 3 : 1,
      ),
    );
    sticker(
      c,
      const Offset(215, 738),
      const Size(290, 94),
      0.03,
      pop(t, 0.75) * (1 + beat(t) * 0.04),
      Inks.red,
      () => _type.write(
        c,
        '${thousands(album.plays)} ${album.plays == 1 ? 'ASCOLTO' : 'ASCOLTI'}',
        0,
        0,
        height: 60,
        width: 256,
        color: Inks.paper,
        middle: true,
      ),
      seed: 40,
    );
  }

  // -- 6: the hours --------------------------------------------------------------------------

  /// How much is listened to around the clock ([u] from 0 to 1), against
  /// the best hour; smooth from one hour to the next.
  double _atHour(double u) {
    if (s.hourMs.length != 24) return 0;
    final h = u * 24, i = h.floor() % 24, f = h - h.floorToDouble();
    final most = s.hourMs.reduce(math.max);
    if (most == 0) return 0;
    return mix(s.hourMs[i] / most, s.hourMs[(i + 1) % 24] / most, f * f * (3 - 2 * f));
  }

  /// A record whose grooves are pushed out by the hours with more music,
  /// the best one in red.
  void _hours(Canvas c, double t, Rect view) {
    c.drawRect(view, fill(Inks.yellow));
    const centre = Offset(195, 402);
    const points = 120;
    final g = easeOut(phase(t, 0.2, 1.3));
    final hours = [for (var a = 0; a < points; a++) _atHour(a / points)];
    final mean = hours.reduce((a, b) => a + b) / points;
    final peak = _peak;
    final shift = frac(t * 0.55), from = (t * 0.55).floor();
    final rings = <(int, Path)>[];
    for (var i = (_reach(view) / 14).ceil() + 2; i >= 3; i--) {
      final r = (i + shift) * 14;
      final near = math.exp(-math.pow((r - 190) / 120, 2)) * 118 * g;
      rings.add((
        i - from,
        Path()..addPolygon([
          for (var a = 0; a < points; a++)
            Offset.fromDirection(
              a / points * 2 * math.pi - math.pi / 2,
              r +
                  (hours[a] - mean) * near +
                  math.sin(a / points * 14 * math.pi + t * 2 + r * 0.03) * 2.4,
            ),
        ], true),
      ));
    }
    void draw(Color a, Color b) {
      final odd = fill(a), even = fill(b);
      for (final (i, ring) in rings) {
        c.drawPath(ring, i.isOdd ? odd : even);
      }
    }

    c
      ..save()
      ..translate(centre.dx, centre.dy);
    draw(Inks.black, Inks.yellow);
    if (s.hourMs.length == 24) {
      double angle(double h) => h / 24 * 2 * math.pi - math.pi / 2;
      final far = _reach(view) * 2;
      c
        ..save()
        ..clipPath(
          Path()..addPolygon([
            Offset.zero,
            Offset.fromDirection(angle(peak - 0.6), far),
            Offset.fromDirection(angle(peak + 0.6), far),
          ], true),
        );
      draw(Inks.red, Inks.paper);
      c.restore();
    }
    for (final (h, p) in const [
      (0, Offset(0, -290)),
      (6, Offset(168, 0)),
      (12, Offset(0, 290)),
      (18, Offset(-168, 0)),
    ]) {
      c.drawRect(Rect.fromCenter(center: p, width: 46, height: 40), fill(Inks.black));
      _type.write(c, _hh(h), p.dx, p.dy, height: 24, color: Inks.paper, middle: true);
    }
    sticker(
      c,
      Offset.zero,
      const Size.square(132),
      math.sin(t) * 0.07,
      pop(t, 0.6) * (1 + beat(t) * 0.05),
      Inks.paper,
      () {
        _type
          ..write(c, 'ORE', 0, -30, height: 17, color: Inks.black)
          ..write(c, _hh(peak), 0, 44, height: 64, max: 110, color: Inks.red);
      },
    );
    c.restore();
    _grain(c, view);
    final when = switch (peak) {
      < 5 => 'DI NOTTE',
      < 12 => 'DI MATTINA',
      < 15 => 'DOPO PRANZO',
      < 19 => 'NEL POMERIGGIO',
      _ => 'DI SERA',
    };
    sticker(c, const Offset(195, 742), const Size(350, 60), -0.02, pop(t, 1), Inks.red, () {
      _type.write(
        c,
        'ALLERTA ROSSA $when',
        0,
        0,
        height: 28,
        width: 318,
        color: Inks.paper,
        middle: true,
      );
    });
    _tape(
      c,
      t,
      view,
      [
        '${s.recordDay.day} ${monthNames[s.recordDay.month]}: '
            '${thousands(s.recordDayMs ~/ 60000)} minuti in un giorno',
        'Il mese più caldo: ${monthNames[s.busiestMonth]}, '
            '${thousands(s.busiestMonthMs ~/ 60000)} minuti',
      ],
      Inks.black,
      Inks.paper,
    );
  }

  // -- 7: the artists ------------------------------------------------------------------------

  /// All the names on one spiral, from the edge to the middle.
  ui.Image _spiral(double reach) {
    // In steps, not to print it again at every pixel of a window's resize.
    final radius = (reach / 120).ceil() * 120.0;
    return press.sheet(
      'spiral$radius',
      Size.square(radius * 2),
      density: math.min(2, 1400 / radius),
      (c) {
        c.translate(radius, radius);
        var angle = 0.0, r = radius * 0.985;
        for (var n = 0, letters = 0; r > 84 && letters < 4000; n++) {
          final name = _up(_names[n % _names.length]);
          final color = switch (n % 3) {
            1 => Inks.yellow,
            2 => Inks.black,
            _ => Inks.paper,
          };
          for (final rune in '$name  '.runes) {
            letters++;
            final pitch = r * 0.155, cap = pitch * 0.79;
            final ch = String.fromCharCode(rune);
            final w = _type.width(ch, cap) * 1.02;
            angle += w / 2 / r;
            c
              ..save()
              ..rotate(angle)
              ..translate(0, -r);
            if (rune != 0x20) {
              _type.write(c, ch, 0, 0, height: cap, color: color, middle: true);
            }
            c.restore();
            angle += w / 2 / r;
            r -= pitch * w / r / (2 * math.pi);
          }
        }
      },
    );
  }

  void _artists(Canvas c, double t, Rect view) {
    c.drawRect(view, fill(Inks.red));
    final spiral = _spiral(_reach(view) + 20);
    final zoom = mix(2.2, 1, easeExpo(phase(t, 0, 1.2)));
    final radius = (_reach(view) + 20) / 120;
    at(c, pageCentre, t * 0.32, zoom, () {
      c.drawImageRect(
        spiral,
        Offset.zero & Size(spiral.width.toDouble(), spiral.height.toDouble()),
        Rect.fromCircle(center: Offset.zero, radius: radius.ceil() * 120),
        Paint()..filterQuality = FilterQuality.medium,
      );
    });
    _grain(c, view);
    sticker(
      c,
      pageCentre,
      const Size(176, 150),
      math.sin(t * 1.2) * 0.06,
      pop(t, 0.5) * (1 + beat(t) * 0.05),
      Inks.yellow,
      () {
        final one = s.artistCount == 1;
        _type
          ..write(c, thousands(s.artistCount), 0, 20, height: 78, max: 146, color: Inks.black)
          ..write(c, one ? 'ARTISTA' : 'ARTISTI', 0, 58, height: 27, width: 146, color: Inks.red);
      },
    );
    if (s.discovered > 0) {
      _tape(
        c,
        t,
        view,
        [
          s.discovered == 1
              ? 'Un brano nuovo in libreria'
              : '${thousands(s.discovered)} brani nuovi in libreria',
          if (s.newSongs.isNotEmpty) 'Il più ascoltato: ${s.newSongs.first.title}',
        ],
        Inks.black,
        Inks.yellow,
      );
    }
  }

  // -- 8: the finale ---------------------------------------------------------------------------

  static const finaleSize = Size(358, 700);

  ui.Image get _finalePage => press.sheet('finale', finaleSize, drawFinale, density: 3);

  /// The last edition: the whole year on one page, also the image to keep.
  void drawFinale(Canvas c) {
    const l = -167.0, r = 167.0, w = 334.0;
    c
      ..save()
      ..translate(finaleSize.width / 2, 350)
      ..drawRect(const Rect.fromLTRB(-179, -350, 179, 350), fill(Inks.paper));
    _masthead(
      c,
      -334,
      w,
      'LIVEPLAYER NOTES ${s.year}',
      s.partial ? 'IL TUO ${s.year} FINORA' : 'IL TUO ${s.year}',
    );
    _type
      ..write(
        c,
        thousands(s.minutes),
        0,
        -130,
        height: 118,
        width: math.min(w, _type.width(thousands(s.minutes), 118) * 1.6),
        color: Inks.black,
      )
      ..write(c, 'MINUTI DI MUSICA', 0, -86, height: 32, width: w, color: Inks.red);

    final artist = s.topArtists.firstOrNull;
    press.album.print(c, const Rect.fromLTRB(l, -74, 47, 92), 3.5, Inks.red, Inks.yellow);
    c.drawRect(const Rect.fromLTRB(55, -74, r, 92), fill(Inks.black));
    if (artist != null) {
      _type
        ..block(
          c,
          _up(artist.name),
          const Rect.fromLTRB(64, -62, 158, 2),
          Inks.yellow,
          maxLines: 3,
          gap: 7,
        )
        ..write(c, thousands(artist.ms ~/ 60000), 111, 48, height: 34, max: 94, color: Inks.paper)
        ..write(c, 'MINUTI', 111, 76, height: 17, width: 94, color: Inks.paper);
    }

    c.drawRect(const Rect.fromLTRB(l, 102, r, 164), fill(Inks.red));
    final album = s.topAlbums.firstOrNull;
    final headline = album != null
        ? '${_up(album.name)} ×${album.plays}'
        : '${thousands(s.plays)} ASCOLTI';
    _type.write(c, headline, 0, 133, height: 36, max: 310, color: Inks.paper, middle: true);

    for (final (i, song) in s.topSongs.take(5).indexed) {
      final y = 194.0 + i * 24;
      _type
        ..write(
          c,
          '${i + 1}  ${_up(song.title)}',
          l,
          y,
          height: 15,
          max: 186,
          color: Inks.black,
          align: TextAlign.left,
        )
        ..write(c, '${song.plays}', 50, y, height: 15, color: Inks.red, align: TextAlign.right);
      if (i < s.topSongs.length - 1) {
        c.drawRect(Rect.fromLTWH(l, y + 4, 217, 1.5), fill(const Color(0xFFB5AA92)));
      }
    }
    for (final (top, paper, ink, n, one, many) in [
      (174.0, Inks.yellow, Inks.black, s.artistCount, 'ARTISTA', 'ARTISTI'),
      (238.0, Inks.blue, Inks.paper, s.songCount, 'CANZONE', 'CANZONI'),
    ]) {
      c.drawRect(Rect.fromLTRB(63, top, r, top + 56), fill(paper));
      _type
        ..write(c, thousands(n), 115, top + 33, height: 26, max: 88, color: ink)
        ..write(c, n == 1 ? one : many, 115, top + 49, height: 12, width: 70, color: ink);
    }
    c.drawRect(const Rect.fromLTRB(l, 304, r, 336), fill(Inks.black));
    _type.write(
      c,
      s.partial ? 'L’ANNO NON È ANCORA FINITO' : 'CONTINUA NEL ${s.year + 1}',
      0,
      320,
      height: 17,
      color: Inks.paper,
      middle: true,
    );
    c.restore();
  }

  void _finale(Canvas c, double t, Rect view) {
    _turningNews(c, t * 0.5, view, inked: false);
    c.drawRect(view, fill(Inks.red.withValues(alpha: 0.82)));
    final page = _finalePage;
    // Room for the button below.
    const scale = 0.95;
    final k = mix(1.9, 1, easeExpo(phase(t, 0.05, 0.35))) * scale;
    at(c, const Offset(195, 402), -0.012 + math.sin(t * 0.9) * 0.006, k, () {
      final box = Rect.fromCenter(
        center: Offset.zero,
        width: finaleSize.width,
        height: finaleSize.height,
      );
      c
        ..drawRect(box.shift(const Offset(8, 10)), fill(Inks.black.withValues(alpha: 0.45)))
        ..drawImageRect(
          page,
          Offset.zero & Size(page.width.toDouble(), page.height.toDouble()),
          box,
          Paint()..filterQuality = FilterQuality.medium,
        );
    });
    _grain(c, view);
  }
}

// -- from one page to the next -----------------------------------------------------------------

/// Draws the passage from [old] to [next] (both as big as [size]), [k] from
/// 0 to 1. Three ways, in turn: [kind].
void drawPassage(Canvas c, Size size, double k, ui.Image old, ui.Image next, int kind) {
  final all = Offset.zero & size;
  void show(ui.Image image, [Rect? to]) => c.drawImageRect(
    image,
    Offset.zero & Size(image.width.toDouble(), image.height.toDouble()),
    to ?? all,
    Paint()..filterQuality = FilterQuality.low,
  );
  final centre = size.center(Offset.zero);
  switch (kind % 3) {
    case 0: // The page is torn open from the middle.
      show(next);
      final reach = centre.distance;
      final hole = tornHole(
        10 + (easeIn(k) * 0.95 + k * 0.4) * reach,
        11,
        jag: 0.22,
      ).transform((Matrix4.translationValues(centre.dx, centre.dy, 0)..rotateZ(k * 0.5)).storage);
      c
        ..drawPath(
          hole,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 44
            ..color = const Color(0x8C000000)
            ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 14),
        )
        ..saveLayer(all, Paint());
      show(old);
      c
        ..drawPath(
          hole,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeJoin = StrokeJoin.round
            ..strokeWidth = 26
            ..color = Inks.torn,
        )
        ..drawPath(hole, Paint()..blendMode = BlendMode.clear)
        ..restore();
    case 1: // The next one comes spinning, as in old films.
      show(old);
      final e = easeOut(k);
      c.drawRect(all, fill(Inks.black.withValues(alpha: e * 0.7)));
      at(c, centre, -(1 - e) * 4 * math.pi, e, () {
        show(next, Rect.fromCenter(center: Offset.zero, width: size.width, height: size.height));
      });
    default: // Rollers take the old page away and bring the new one.
      c.drawRect(all, fill(Inks.black));
      const strips = 7, slices = 14;
      final h = size.height / strips;
      for (var i = 0; i < strips; i++) {
        final q = easeOut(phase(k, i * 0.055, 0.67));
        final bent = math.sin(q * math.pi);
        for (var j = 0; j < slices; j++) {
          final a0 = (j / slices - 0.5) * math.pi, a1 = ((j + 1) / slices - 0.5) * math.pi;
          final y0 = mix(j / slices, math.sin(a0) * 0.5 + 0.5, bent);
          final y1 = mix((j + 1) / slices, math.sin(a1) * 0.5 + 0.5, bent);
          // Three turns: old, old again, then new.
          final v = j / slices + q * (i.isOdd ? 3 : -3);
          final turn = v.floor().abs();
          final image = turn < 2 && q < 1 ? old : next;
          final ih = image.height / strips;
          final row = Rect.fromLTWH(0, i * h + y0 * h, size.width, (y1 - y0) * h + 0.8);
          c.drawImageRect(
            image,
            Rect.fromLTWH(
              0,
              (i + math.min(frac(v), 1 - 1 / slices)) * ih,
              image.width.toDouble(),
              ih / slices,
            ),
            row,
            Paint()..filterQuality = FilterQuality.low,
          );
          if (bent > 0.02) {
            c.drawRect(
              row,
              fill(
                Inks.black.withValues(
                  alpha: bent * 0.7 * math.pow(1 - math.cos((a0 + a1) / 2), 1.4),
                ),
              ),
            );
          }
        }
      }
  }
}
