import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme.dart';
import '../../data/db/database.dart' show Song;
import '../../providers.dart';
import '../../widgets/cover_art.dart';
import '../../widgets/dialogs.dart';
import '../../widgets/vinyl_disc.dart';
import '../player/equalizer.dart';
import '../player/player_controller.dart' show audioPlayerProvider;
import 'wrapped_music.dart';
import 'wrapped_stats.dart';

/// The recap of [year]; null when nothing was listened to (or no history).
final wrappedProvider = FutureProvider.autoDispose.family<WrappedStats?, int>((ref, year) async {
  final plays = await ref.read(playsRepositoryProvider).ofYear(year);
  final songs = await ref.watch(songsProvider.future);
  return computeWrapped(plays, year, library: songs);
});

/// Opens the recap of [stats], over the whole screen.
void openWrapped(BuildContext context, WrappedStats stats) =>
    Navigator.of(context, rootNavigator: true).push(
      PageRouteBuilder<void>(
        transitionDuration: const Duration(milliseconds: 350),
        reverseTransitionDuration: const Duration(milliseconds: 250),
        pageBuilder: (_, _, _) => WrappedScreen(stats: stats),
        transitionsBuilder: (_, animation, _, child) => FadeTransition(
          opacity: animation,
          child: SlideTransition(
            position: Tween(
              begin: const Offset(0, 0.06),
              end: Offset.zero,
            ).animate(CurvedAnimation(parent: animation, curve: Curves.easeOutCubic)),
            child: child,
          ),
        ),
      ),
    );

/// "Il tuo 2026": the year in music, page after page, like stories. Tap (or
/// the right arrow) for the next page, the left side (or arrow) to go back.
/// Every page plays its song ([WrappedMusic]).
class WrappedScreen extends ConsumerStatefulWidget {
  const WrappedScreen({super.key, required this.stats, this.initialPage = 0});

  final WrappedStats stats;
  final int initialPage;

  @override
  ConsumerState<WrappedScreen> createState() => _WrappedScreenState();
}

class _WrappedScreenState extends ConsumerState<WrappedScreen> {
  late final _pages = _buildPages(widget.stats);
  late final _controller = PageController(initialPage: widget.initialPage);
  late int _page = widget.initialPage;
  final _focus = FocusNode();
  late final WrappedMusic _music;
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    _music = WrappedMusic(
      createEngine: ref.read(wrappedEngineProvider),
      main: ref.read(audioPlayerProvider),
      absolute: ref.read(appPathsProvider).absolute,
      equalizer: () => ref.read(equalizerProvider),
    );
    _lifecycle = AppLifecycleListener(onHide: _music.hide, onShow: _music.unhide);
    unawaited(_music.show(_pages[_page].songs));
  }

  @override
  void dispose() {
    unawaited(_music.close());
    _lifecycle.dispose();
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _go(int delta) {
    final to = _page + delta;
    if (to < 0) return;
    if (to >= _pages.length) {
      Navigator.of(context).pop();
      return;
    }
    unawaited(
      _controller.animateToPage(
        to,
        duration: const Duration(milliseconds: 420),
        curve: Curves.easeInOutCubic,
      ),
    );
  }

  /// The pages, each with the songs it can play (the first with a file; with
  /// none, the music of the page before goes on).
  List<({Widget page, List<Song?> songs})> _buildPages(WrappedStats s) {
    final top = [for (final t in s.topSongs) t.song];
    return [
      // The first place is kept for its own page.
      (page: _IntroPage(stats: s), songs: [...top.skip(1), ...top.take(1)]),
      (page: _MinutesPage(stats: s), songs: const []),
      if (s.topArtists.isNotEmpty)
        (page: _ArtistPage(stats: s), songs: [for (final a in s.topArtists.take(1)) a.song]),
      (page: _TopSongsPage(stats: s), songs: top),
      if (s.topAlbums.isNotEmpty) (page: _AlbumPage(stats: s), songs: [s.topAlbums.first.song]),
      (page: _TimePage(stats: s), songs: top.skip(2).toList()),
      if (s.discovered > 0)
        (page: _DiscoveredPage(stats: s), songs: [for (final n in s.newSongs) n.song]),
      (page: _SummaryPage(stats: s), songs: top),
    ];
  }

  @override
  Widget build(BuildContext context) => Focus(
    focusNode: _focus,
    autofocus: true,
    onKeyEvent: (_, e) {
      if (e is! KeyDownEvent) return KeyEventResult.ignored;
      if (e.logicalKey == LogicalKeyboardKey.arrowRight ||
          e.logicalKey == LogicalKeyboardKey.space) {
        _go(1);
      } else if (e.logicalKey == LogicalKeyboardKey.arrowLeft) {
        _go(-1);
      } else if (e.logicalKey == LogicalKeyboardKey.escape) {
        Navigator.of(context).pop();
      } else {
        return KeyEventResult.ignored;
      }
      return KeyEventResult.handled;
    },
    child: Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        children: [
          const Positioned.fill(child: _Backdrop()),
          PageView(
            controller: _controller,
            onPageChanged: (p) {
              setState(() => _page = p);
              unawaited(_music.show(_pages[p].songs));
            },
            children: [
              for (final (i, page) in _pages.indexed)
                // A tap on the left third goes back, anywhere else forward.
                LayoutBuilder(
                  builder: (context, c) => GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTapUp: (d) => _go(d.localPosition.dx < c.maxWidth / 3 ? -1 : 1),
                    child: _PageFrame(active: i == _page, child: page.page),
                  ),
                ),
            ],
          ),
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 4, 0),
              child: Row(
                children: [
                  for (var i = 0; i < _pages.length; i++) ...[
                    if (i > 0) const SizedBox(width: 4),
                    Expanded(
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 250),
                        height: 3,
                        color: i <= _page ? LpColors.textPrimary : Colors.white24,
                      ),
                    ),
                  ],
                  ValueListenableBuilder(
                    valueListenable: _music.muted,
                    builder: (context, muted, _) => IconButton(
                      tooltip: muted ? 'Attiva audio' : 'Silenzia',
                      icon: Icon(muted ? Icons.volume_off_outlined : Icons.volume_up_outlined),
                      onPressed: _music.toggleMute,
                    ),
                  ),
                  IconButton(
                    tooltip: 'Chiudi',
                    icon: const Icon(Icons.close),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

/// Each page fades and rises into place when it becomes the current one.
/// Whatever its height, it fits: on a short window it scales down.
class _PageFrame extends StatelessWidget {
  const _PageFrame({required this.active, required this.child});

  final bool active;
  final Widget child;

  @override
  Widget build(BuildContext context) => AnimatedOpacity(
    opacity: active ? 1 : 0.2,
    duration: const Duration(milliseconds: 500),
    child: AnimatedSlide(
      offset: active ? Offset.zero : const Offset(0, 0.03),
      duration: const Duration(milliseconds: 600),
      curve: Curves.easeOutCubic,
      child: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(24, 52, 24, 24),
              child: LayoutBuilder(
                builder: (context, c) => FittedBox(
                  fit: BoxFit.scaleDown,
                  child: SizedBox(
                    width: c.maxWidth,
                    child: _Room(width: c.maxWidth, height: c.maxHeight, child: child),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

/// The room a page has, for the size of its record.
class _Room extends InheritedWidget {
  const _Room({required this.width, required this.height, required super.child});

  final double width;
  final double height;

  /// A record as big as the page allows: [widthShare] of the width, at most
  /// [heightShare] of the height.
  static double record(BuildContext context, {double widthShare = 0.82, double heightShare = 0.5}) {
    final room = context.dependOnInheritedWidgetOfExactType<_Room>()!;
    return math.min(room.width * widthShare, room.height * heightShare).clamp(120.0, 420.0);
  }

  @override
  bool updateShouldNotify(_Room old) => old.width != width || old.height != height;
}

/// Behind every page: the grooves of a huge record, the page in its middle,
/// and a red glow where the needle is.
class _Backdrop extends StatelessWidget {
  const _Backdrop();

  @override
  Widget build(BuildContext context) => const IgnorePointer(
    child: CustomPaint(painter: _BackdropPainter(), size: Size.infinite),
  );
}

class _BackdropPainter extends CustomPainter {
  const _BackdropPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final r = size.longestSide * 0.75;
    canvas.drawRect(
      Offset.zero & size,
      Paint()
        ..shader = RadialGradient(
          colors: [LpColors.accent.withValues(alpha: 0.32), const Color(0xFF0B0B0B)],
          stops: const [0, 0.55],
        ).createShader(Rect.fromCircle(center: c, radius: r)),
    );
    final groove = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    for (var gr = 40.0; gr < r; gr += 6) {
      groove.color = Colors.white.withValues(alpha: (gr ~/ 6) % 4 == 0 ? 0.035 : 0.014);
      canvas.drawCircle(c, gr, groove);
    }
  }

  @override
  bool shouldRepaint(_BackdropPainter old) => false;
}

// -- shared pieces -----------------------------------------------------------------

const _kicker = TextStyle(
  fontFamily: LpFonts.label,
  fontSize: 13,
  letterSpacing: 1.6,
  fontWeight: FontWeight.w700,
  color: LpColors.accentBright,
);

TextStyle _big(double size) => TextStyle(
  fontFamily: LpFonts.display,
  fontSize: size,
  fontWeight: FontWeight.w800,
  height: 1.02,
  letterSpacing: -1,
  color: LpColors.textPrimary,
);

/// A big name on at most two lines: a word wider than the page makes the
/// text smaller, instead of breaking in the middle.
class _BigName extends StatelessWidget {
  const _BigName(this.text, {required this.size});

  final String text;
  final double size;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, c) {
      final scaler = MediaQuery.textScalerOf(context);
      var widest = 0.0;
      for (final word in text.split(RegExp(r'\s+'))) {
        final painter = TextPainter(
          text: TextSpan(text: word, style: _big(size)),
          textDirection: TextDirection.ltr,
          textScaler: scaler,
        )..layout();
        widest = math.max(widest, painter.width);
        painter.dispose();
      }
      // A hair less than the room, so rounding never sends a letter below.
      final fit = widest > c.maxWidth ? c.maxWidth / widest * 0.98 : 1.0;
      return Text(
        text,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        textAlign: TextAlign.center,
        style: _big(size * fit).copyWith(letterSpacing: -fit),
      );
    },
  );
}

const _body = TextStyle(fontSize: 17, height: 1.4, color: LpColors.textSecondary);

/// Small uppercase print, like the text on a label.
TextStyle _mono(double size, Color color) => TextStyle(
  fontFamily: LpFonts.label,
  fontSize: size,
  fontWeight: FontWeight.w700,
  letterSpacing: size * 0.12,
  color: color,
);

/// 1234567 → "1.234.567".
String _thousands(int n) {
  final s = '$n';
  final out = StringBuffer();
  for (var i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) out.write('.');
    out.write(s[i]);
  }
  return out.toString();
}

/// 3 h 12 min, or 45 min.
String _duration(int ms) {
  final minutes = ms ~/ 60000;
  if (minutes < 60) return '$minutes min';
  final h = minutes ~/ 60;
  final m = minutes % 60;
  return m == 0 ? '$h h' : '$h h $m min';
}

String _year(WrappedStats s) => s.partial ? '${s.year} finora' : '${s.year}';

String _capital(String s) => s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);

/// A page: a kicker on top, then everything centred.
class _Page extends StatelessWidget {
  const _Page({required this.kicker, required this.children});

  final String kicker;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      Text(kicker, style: _kicker, textAlign: TextAlign.center),
      const SizedBox(height: 22),
      ...children,
    ],
  );
}

/// A record with a printed label: [ring] written around the edge of the
/// label (it turns with the record), [center] in its middle (it stays
/// upright, to be read).
class _LabelRecord extends StatefulWidget {
  const _LabelRecord({
    required this.size,
    required this.labelColor,
    required this.inkColor,
    this.ring,
    this.center,
    this.labelFraction = 0.6,
  });

  final double size;
  final Color labelColor;
  final Color inkColor;
  final String? ring;
  final Widget? center;
  final double labelFraction;

  @override
  State<_LabelRecord> createState() => _LabelRecordState();
}

class _LabelRecordState extends State<_LabelRecord> with SingleTickerProviderStateMixin {
  /// One turn every 7.2 s: slower than the player, it is a backdrop.
  late final _spin = AnimationController(vsync: this, duration: const Duration(milliseconds: 7200))
    ..repeat();

  @override
  void dispose() {
    _spin.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final size = widget.size;
    final label = size * widget.labelFraction;
    return SizedBox.square(
      dimension: size,
      child: Stack(
        alignment: Alignment.center,
        children: [
          DecoratedBox(
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.6),
                  blurRadius: size * 0.08,
                  offset: Offset(size * 0.02, size * 0.03),
                ),
              ],
            ),
            child: RotationTransition(
              turns: _spin,
              child: CustomPaint(
                size: Size.square(size),
                painter: _DiscPainter(
                  label: label / size,
                  labelColor: widget.labelColor,
                  ink: widget.inkColor,
                  ring: widget.ring,
                  ringSize: size * 0.034,
                ),
              ),
            ),
          ),
          const IgnorePointer(
            child: CustomPaint(size: Size.infinite, painter: _SheenPainter()),
          ),
          if (widget.center case final center?)
            SizedBox.square(
              dimension: label * 0.66,
              child: Center(
                child: FittedBox(fit: BoxFit.scaleDown, child: center),
              ),
            ),
        ],
      ),
    );
  }
}

/// Black vinyl with its grooves, the label, the text around the label and
/// the spindle hole.
class _DiscPainter extends CustomPainter {
  const _DiscPainter({
    required this.label,
    required this.labelColor,
    required this.ink,
    required this.ring,
    required this.ringSize,
  });

  /// The label's diameter, as a share of the record's.
  final double label;
  final Color labelColor;
  final Color ink;
  final String? ring;
  final double ringSize;

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final r = size.shortestSide / 2;
    paintVinyl(canvas, c, r, from: label);
    final lr = r * label;
    canvas.drawCircle(c, lr, Paint()..color = labelColor);
    // The edge of the label, pressed a little into the vinyl.
    canvas.drawCircle(
      c,
      lr,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = r * 0.012
        ..color = Colors.black.withValues(alpha: 0.35),
    );
    if (ring case final text?) {
      paintRingText(canvas, c, lr - ringSize * 1.25, text, _mono(ringSize, ink));
    }
    canvas.drawCircle(c, math.max(2.5, r * 0.028), Paint()..color = const Color(0xFF0B0B0B));
  }

  @override
  bool shouldRepaint(_DiscPainter old) =>
      old.label != label ||
      old.labelColor != labelColor ||
      old.ink != ink ||
      old.ring != ring ||
      old.ringSize != ringSize;
}

/// The vinyl of a record of radius [r]: black, with grooves from the edge
/// down to [from] (a share of [r], where the label starts).
void paintVinyl(Canvas canvas, Offset c, double r, {required double from}) {
  canvas.drawCircle(
    c,
    r,
    Paint()
      ..shader = const RadialGradient(colors: [Color(0xFF1C1C1C), Color(0xFF0A0A0A)])
          .createShader(Rect.fromCircle(center: c, radius: r)),
  );
  final groove = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = math.max(0.5, r * 0.004);
  final count = (r / 2.2).clamp(8, 120).round();
  for (var i = 0; i < count; i++) {
    groove.color = Colors.white.withValues(alpha: i % 3 == 0 ? 0.05 : 0.022);
    canvas.drawCircle(c, r * (from + 0.04 + (0.94 - from) * i / count), groove);
  }
  // Two quiet tracks between the songs, and the red of the brand on the rim.
  final gap = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = r * 0.012
    ..color = Colors.black.withValues(alpha: 0.6);
  canvas.drawCircle(c, r * (from + (0.96 - from) * 0.35), gap);
  canvas.drawCircle(c, r * (from + (0.96 - from) * 0.7), gap);
  canvas.drawCircle(
    c,
    r * 0.985,
    Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = r * 0.012
      ..color = LpColors.accent.withValues(alpha: 0.3),
  );
  // A small mark: the spin shows even on plain grooves.
  canvas.drawArc(
    Rect.fromCircle(center: c, radius: r * (from + 0.2)),
    -math.pi / 2,
    0.4,
    false,
    Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = r * 0.014
      ..strokeCap = StrokeCap.round
      ..color = Colors.white.withValues(alpha: 0.05),
  );
}

/// [text] written all around a circle of radius [r], upright at the top,
/// repeated to close the circle (or smaller, to fit once).
void paintRingText(Canvas canvas, Offset c, double r, String text, TextStyle style) {
  List<TextPainter> lay(TextStyle st) => [
    for (final ch in text.characters)
      TextPainter(
        text: TextSpan(text: ch, style: st),
        textDirection: TextDirection.ltr,
      )..layout(),
  ];
  var glyphs = lay(style);
  final circle = 2 * math.pi * r;
  var length = glyphs.fold(0.0, (sum, g) => sum + g.width);
  if (length > circle) {
    final shrunk = style.copyWith(
      fontSize: style.fontSize! * circle / length,
      letterSpacing: (style.letterSpacing ?? 0) * circle / length,
    );
    glyphs = lay(shrunk);
    length = glyphs.fold(0.0, (sum, g) => sum + g.width);
  }
  final times = math.max(1, (circle / length).floor());
  // The rest of the circle, shared between the letters.
  final extra = (circle - times * length) / (times * glyphs.length);
  var angle = -math.pi / 2;
  for (var t = 0; t < times; t++) {
    for (final g in glyphs) {
      final w = g.width + extra;
      final mid = angle + w / 2 / r;
      canvas
        ..save()
        ..translate(c.dx, c.dy)
        ..rotate(mid + math.pi / 2)
        ..translate(0, -r);
      g.paint(canvas, Offset(-g.width / 2, -g.height / 2));
      canvas.restore();
      angle += w / r;
    }
  }
}

/// The light on the record: it does not turn, which makes the spin readable.
class _SheenPainter extends CustomPainter {
  const _SheenPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final r = size.shortestSide / 2;
    canvas.drawCircle(
      c,
      r,
      Paint()
        ..shader = SweepGradient(
          colors: [
            Colors.white.withValues(alpha: 0),
            Colors.white.withValues(alpha: 0.08),
            Colors.white.withValues(alpha: 0),
            Colors.white.withValues(alpha: 0),
            Colors.white.withValues(alpha: 0.05),
            Colors.white.withValues(alpha: 0),
          ],
          stops: const [0.0, 0.08, 0.18, 0.5, 0.58, 0.68],
          transform: const GradientRotation(-math.pi / 3),
        ).createShader(Rect.fromCircle(center: c, radius: r)),
    );
  }

  @override
  bool shouldRepaint(_SheenPainter old) => false;
}

/// The tonearm resting on the edge of a record of diameter [disc] whose
/// centre is at (disc / 2, disc / 2); the pivot stands to its upper right.
class _TonearmPainter extends CustomPainter {
  const _TonearmPainter(this.disc);

  final double disc;

  @override
  void paint(Canvas canvas, Size size) {
    final d = disc;
    final pivot = Offset(d * 1.07, d * 0.1);
    final needle = Offset(d * 0.86, d * 0.6);
    final elbow = Offset(d * 1.0, d * 0.5);
    // The base.
    canvas.drawCircle(pivot, d * 0.075, Paint()..color = const Color(0xFF2A2A2A));
    canvas.drawCircle(
      pivot,
      d * 0.075,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = d * 0.008
        ..color = Colors.white.withValues(alpha: 0.18),
    );
    final arm = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = d * 0.022
      ..shader = const LinearGradient(colors: [Color(0xFFE8E8E8), Color(0xFF8A8A8A)])
          .createShader(Rect.fromPoints(pivot, needle));
    canvas.drawPath(
      Path()
        ..moveTo(pivot.dx, pivot.dy)
        ..lineTo(elbow.dx, elbow.dy)
        ..lineTo(needle.dx + d * 0.03, needle.dy - d * 0.05),
      arm..style = PaintingStyle.stroke,
    );
    // The counterweight behind the pivot, and the head with the needle.
    canvas.drawCircle(
      pivot.translate(d * 0.02, -d * 0.06),
      d * 0.04,
      Paint()..color = const Color(0xFF555555),
    );
    canvas
      ..save()
      ..translate(needle.dx, needle.dy)
      ..rotate(0.5);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(center: Offset.zero, width: d * 0.06, height: d * 0.11),
        Radius.circular(d * 0.01),
      ),
      Paint()..color = const Color(0xFFD0D0D0),
    );
    canvas.drawRect(
      Rect.fromCenter(center: Offset(0, d * 0.035), width: d * 0.06, height: d * 0.012),
      Paint()..color = LpColors.accent,
    );
    canvas.restore();
    canvas.drawCircle(pivot, d * 0.025, Paint()..color = const Color(0xFFBDBDBD));
  }

  @override
  bool shouldRepaint(_TonearmPainter old) => old.disc != disc;
}

/// A round sticker, like the ones on the shrink-wrap of a new record.
class _Sticker extends StatelessWidget {
  const _Sticker({required this.text, required this.size});

  final String text;
  final double size;

  @override
  Widget build(BuildContext context) => Transform.rotate(
    angle: -0.2,
    child: Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: LpColors.textPrimary,
        shape: BoxShape.circle,
        boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.5), blurRadius: 10)],
      ),
      child: Padding(
        padding: EdgeInsets.all(size * 0.14),
        child: FittedBox(
          child: Text(
            text,
            textAlign: TextAlign.center,
            style: _big(size * 0.36).copyWith(color: LpColors.accent, letterSpacing: 0),
          ),
        ),
      ),
    ),
  );
}

// -- the pages ------------------------------------------------------------------------

/// The record goes on the turntable: the year on its label.
class _IntroPage extends StatelessWidget {
  const _IntroPage({required this.stats});
  final WrappedStats stats;

  @override
  Widget build(BuildContext context) {
    final disc = _Room.record(context, widthShare: 0.72, heightShare: 0.52);
    return _Page(
      kicker: 'LIVEPLAYER WRAPPED',
      children: [
        Text(
          stats.partial ? 'Il tuo anno,\nfinora' : 'Il tuo anno',
          style: _big(40),
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 26),
        SizedBox(
          width: disc * 1.16,
          height: disc,
          child: Stack(
            children: [
              _LabelRecord(
                size: disc,
                labelColor: LpColors.accent,
                inkColor: LpColors.textPrimary.withValues(alpha: 0.85),
                ring: 'LIVEPLAYER · WRAPPED · LATO A · 33 GIRI · ',
                center: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text('${stats.year}', style: _big(64).copyWith(letterSpacing: -2)),
                    const SizedBox(height: 4),
                    Text(stats.partial ? 'FINORA' : 'STEREO', style: _mono(18, Colors.white70)),
                  ],
                ),
              ),
              Positioned.fill(
                child: IgnorePointer(child: CustomPaint(painter: _TonearmPainter(disc))),
              ),
            ],
          ),
        ),
        const SizedBox(height: 30),
        const Text(
          'Un anno di dischi, giro dopo giro.\nTocca per abbassare la puntina.',
          style: _body,
          textAlign: TextAlign.center,
        ),
      ],
    );
  }
}

/// The minutes, printed big on a white promo label.
class _MinutesPage extends StatelessWidget {
  const _MinutesPage({required this.stats});
  final WrappedStats stats;

  @override
  Widget build(BuildContext context) {
    final disc = _Room.record(context, widthShare: 0.86, heightShare: 0.56);
    final hours = stats.totalMs ~/ 3600000;
    return _Page(
      kicker: 'NEL ${_year(stats).toUpperCase()} HAI ASCOLTATO',
      children: [
        _LabelRecord(
          size: disc,
          labelFraction: 0.66,
          labelColor: LpColors.textPrimary,
          inkColor: LpColors.accent,
          ring:
              '${_thousands(stats.plays)} ASCOLTI · ${stats.songCount} BRANI · '
              '${stats.artistCount} ARTISTI · ',
          center: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                _thousands(stats.minutes),
                style: _big(64).copyWith(color: const Color(0xFF121212), letterSpacing: 0),
              ),
              const SizedBox(height: 6),
              Text('MINUTI', style: _mono(22, LpColors.accent)),
            ],
          ),
        ),
        const SizedBox(height: 30),
        Text(
          hours >= 48
              ? 'Più di ${hours ~/ 24} giorni interi con la puntina sul disco.'
              : '${_duration(stats.totalMs)} con la puntina sul disco.',
          style: _body,
          textAlign: TextAlign.center,
        ),
      ],
    );
  }
}

class _ArtistPage extends StatelessWidget {
  const _ArtistPage({required this.stats});
  final WrappedStats stats;

  @override
  Widget build(BuildContext context) {
    final top = stats.topArtists.first;
    final disc = _Room.record(context, widthShare: 0.8, heightShare: 0.48);
    final others = stats.topArtists.skip(1).toList();
    return _Page(
      kicker: "IL TUO ARTISTA DELL'ANNO",
      children: [
        SizedBox.square(
          dimension: disc * 1.08,
          child: Stack(
            children: [
              Center(
                child: VinylDisc(song: top.song, size: disc, spinning: true),
              ),
              Positioned(
                right: 0,
                top: 0,
                child: _Sticker(text: 'N°1', size: disc * 0.26),
              ),
            ],
          ),
        ),
        const SizedBox(height: 22),
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(top.name, style: _big(52), textAlign: TextAlign.center),
        ),
        const SizedBox(height: 8),
        Text(
          '${_duration(top.ms)} insieme · ${top.plays} ascolti',
          style: _body,
          textAlign: TextAlign.center,
        ),
        if (others.isNotEmpty) ...[
          const SizedBox(height: 22),
          Wrap(
            alignment: WrapAlignment.center,
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final (i, a) in others.indexed)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  decoration: BoxDecoration(
                    border: Border.all(color: Colors.white24),
                    borderRadius: BorderRadius.circular(40),
                  ),
                  child: Text.rich(
                    TextSpan(
                      children: [
                        TextSpan(text: '${i + 2}  ', style: _mono(12, LpColors.accentBright)),
                        TextSpan(
                          text: a.name,
                          style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ],
      ],
    );
  }
}

/// The songs, as the tracklist on the back of a sleeve: side A, A1 to A5.
class _TopSongsPage extends StatelessWidget {
  const _TopSongsPage({required this.stats});
  final WrappedStats stats;

  @override
  Widget build(BuildContext context) {
    final first = stats.topSongs.first;
    final disc = _Room.record(context, widthShare: 0.5, heightShare: 0.3);
    return _Page(
      kicker: 'I TUOI BRANI PIÙ ASCOLTATI',
      children: [
        VinylDisc(song: first.song, size: disc, spinning: true),
        const SizedBox(height: 18),
        Container(
          padding: const EdgeInsets.fromLTRB(18, 14, 18, 10),
          decoration: BoxDecoration(
            color: const Color(0xFF161616).withValues(alpha: 0.85),
            border: Border.all(color: Colors.white12),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Expanded(
                    child: Text(
                      'LATO A',
                      maxLines: 1,
                      softWrap: false,
                      overflow: TextOverflow.fade,
                      style: TextStyle(fontFamily: LpFonts.poster, fontSize: 26, height: 1),
                    ),
                  ),
                  Text('ASCOLTI', style: _mono(10, LpColors.textSecondary)),
                ],
              ),
              const SizedBox(height: 8),
              for (final (i, s) in stats.topSongs.indexed)
                Container(
                  padding: const EdgeInsets.symmetric(vertical: 9),
                  decoration: const BoxDecoration(
                    border: Border(top: BorderSide(color: Colors.white12)),
                  ),
                  child: Row(
                    children: [
                      SizedBox(
                        width: 34,
                        child: Text(
                          'A${i + 1}',
                          style: _mono(14, i == 0 ? LpColors.accentBright : Colors.white60),
                        ),
                      ),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              s.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: i == 0 ? 18 : 16,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            Text(
                              s.artist,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(color: LpColors.textSecondary, fontSize: 13),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 10),
                      Text('${s.plays}', style: _mono(14, LpColors.textPrimary)),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

/// The album of the year: its sleeve, the record pulled out.
class _AlbumPage extends StatelessWidget {
  const _AlbumPage({required this.stats});
  final WrappedStats stats;

  @override
  Widget build(BuildContext context) {
    final album = stats.topAlbums.first;
    final side = _Room.record(context, widthShare: 0.6, heightShare: 0.42);
    return _Page(
      kicker: "L'ALBUM DELL'ANNO",
      children: [
        SizedBox(
          height: side,
          width: side * 1.5,
          child: Stack(
            children: [
              Positioned(
                left: side * 0.5,
                child: VinylDisc(song: album.song, size: side, spinning: true),
              ),
              DecoratedBox(
                decoration: BoxDecoration(
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.6),
                      blurRadius: 18,
                      offset: const Offset(6, 6),
                    ),
                  ],
                ),
                child: CoverArt(song: album.song, size: side, radius: 0),
              ),
            ],
          ),
        ),
        const SizedBox(height: 26),
        _BigName(album.name, size: 40),
        const SizedBox(height: 8),
        Text(
          '${album.artist} · ${_duration(album.ms)} di ascolto',
          style: _body,
          textAlign: TextAlign.center,
        ),
      ],
    );
  }
}

/// The year as a record: one groove a month, January on the edge and
/// December by the label, brighter the more you listened.
class _TimePage extends StatelessWidget {
  const _TimePage({required this.stats});
  final WrappedStats stats;

  @override
  Widget build(BuildContext context) {
    final d = stats.recordDay;
    final disc = _Room.record(context, widthShare: 0.84, heightShare: 0.5);
    final months = stats.monthMs.length == 12
        ? stats.monthMs
        : [for (var m = 1; m <= 12; m++) m == stats.busiestMonth ? stats.busiestMonthMs : 0];
    return _Page(
      kicker: 'IL TUO ANNO, SOLCO PER SOLCO',
      children: [
        SizedBox.square(
          dimension: disc,
          child: Stack(
            alignment: Alignment.center,
            children: [
              CustomPaint(
                size: Size.square(disc),
                painter: _MonthsPainter(months: months, busiest: stats.busiestMonth),
              ),
              const IgnorePointer(
                child: CustomPaint(size: Size.infinite, painter: _SheenPainter()),
              ),
              SizedBox.square(
                dimension: disc * _MonthsPainter.label * 0.78,
                // Above and below the spindle hole, never across it.
                child: Column(
                  children: [
                    Expanded(
                      child: Align(
                        alignment: const Alignment(0, 0.3),
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text('IL TUO MESE', style: _mono(9, Colors.white70)),
                        ),
                      ),
                    ),
                    Expanded(
                      child: Align(
                        alignment: const Alignment(0, -0.3),
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            _capital(monthNames[stats.busiestMonth]),
                            style: _big(26).copyWith(letterSpacing: -0.5),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        Text.rich(
          TextSpan(
            style: const TextStyle(color: LpColors.textSecondary, fontSize: 12),
            children: [
              TextSpan(text: 'GEN ', style: _mono(10, LpColors.textSecondary)),
              const TextSpan(text: 'sul bordo, '),
              TextSpan(text: 'DIC ', style: _mono(10, LpColors.textSecondary)),
              const TextSpan(text: 'vicino all’etichetta'),
            ],
          ),
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 22),
        Text(
          '${_duration(stats.busiestMonthMs)} di musica a ${monthNames[stats.busiestMonth]}.',
          style: _body.copyWith(color: LpColors.textPrimary),
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 18),
        Text('IL GIORNO RECORD', style: _kicker.copyWith(fontSize: 12)),
        const SizedBox(height: 6),
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Text('${d.day} ${monthNames[d.month]}', style: _big(36)),
        ),
        const SizedBox(height: 4),
        Text(
          '${_duration(stats.recordDayMs)} senza fermarti (quasi).',
          style: _body,
          textAlign: TextAlign.center,
        ),
      ],
    );
  }
}

class _MonthsPainter extends CustomPainter {
  const _MonthsPainter({required this.months, required this.busiest});

  final List<int> months;

  /// 1 to 12.
  final int busiest;

  /// The label's diameter, as a share of the record's.
  static const label = 0.44;

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final r = size.shortestSide / 2;
    paintVinyl(canvas, c, r, from: label);
    final most = months.fold(0, math.max);
    final outer = r * 0.95;
    final inner = r * (label + 0.04);
    final band = (outer - inner) / 12;
    for (var m = 0; m < 12; m++) {
      final mid = outer - band * (m + 0.5);
      final share = most == 0 ? 0.0 : months[m] / most;
      final isBest = m + 1 == busiest;
      final color = isBest
          ? LpColors.accentBright
          : Color.lerp(const Color(0xFF222222), const Color(0xFF8E3B35), share)!;
      canvas.drawCircle(
        c,
        mid,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = band * (isBest ? 0.86 : 0.7)
          ..color = color,
      );
      // Its own grooves, so it still reads as vinyl.
      final groove = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = math.max(0.5, r * 0.003)
        ..color = Colors.black.withValues(alpha: 0.25);
      for (final f in const [-0.22, 0.0, 0.22]) {
        canvas.drawCircle(c, mid + band * f, groove);
      }
    }
    canvas.drawCircle(c, r * label, Paint()..color = LpColors.accent);
    canvas.drawCircle(c, math.max(2.5, r * 0.028), Paint()..color = const Color(0xFF0B0B0B));
  }

  @override
  bool shouldRepaint(_MonthsPainter old) => old.months != months || old.busiest != busiest;
}

/// New records on the pile: their covers fanned out, the count on top.
class _DiscoveredPage extends StatelessWidget {
  const _DiscoveredPage({required this.stats});
  final WrappedStats stats;

  @override
  Widget build(BuildContext context) {
    final disc = _Room.record(context, widthShare: 0.42, heightShare: 0.3);
    final songs = stats.newSongs.isEmpty
        ? const <WrappedSong?>[null, null, null]
        : stats.newSongs.take(5).toList();
    final step = disc * 0.42;
    final width = disc + step * (songs.length - 1);
    return _Page(
      kicker: 'NUOVI DISCHI NELLA PILA',
      children: [
        SizedBox(
          width: width,
          height: disc * 1.1,
          child: Stack(
            children: [
              // The first one, the most played, on top.
              for (var i = songs.length - 1; i >= 0; i--)
                Positioned(
                  left: step * i,
                  top: (i.isEven ? 0.0 : disc * 0.1),
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      boxShadow: [
                        BoxShadow(color: Colors.black.withValues(alpha: 0.6), blurRadius: 14),
                      ],
                    ),
                    child: VinylDisc(song: songs[i]?.song, size: disc, spinning: i == 0),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 26),
        Text('${stats.discovered}', style: _big(110).copyWith(color: LpColors.accentBright)),
        Text(stats.discovered == 1 ? 'brano nuovo' : 'brani nuovi', style: _big(36)),
        const SizedBox(height: 18),
        Text(
          [
            'Aggiunti alla libreria nel ${stats.year} e già consumati.',
            if (stats.newSongs.isNotEmpty) 'Il più ascoltato: ${stats.newSongs.first.title}.',
          ].join('\n'),
          style: _body,
          textAlign: TextAlign.center,
        ),
      ],
    );
  }
}

/// The last page: everything on one card, to keep as an image.
class _SummaryPage extends ConsumerStatefulWidget {
  const _SummaryPage({required this.stats});
  final WrappedStats stats;

  @override
  ConsumerState<_SummaryPage> createState() => _SummaryPageState();
}

class _SummaryPageState extends ConsumerState<_SummaryPage> {
  final _card = GlobalKey();

  Future<void> _save() async {
    try {
      final boundary = _card.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final image = await boundary.toImage(pixelRatio: 3);
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      if (png == null) return;
      final saved = await FilePicker.saveFile(
        dialogTitle: 'Salva il tuo Wrapped',
        fileName: 'LivePlayer Wrapped ${widget.stats.year}.png',
        bytes: png.buffer.asUint8List(),
        mimeType: 'image/png',
      );
      if (saved != null && mounted) showSnack(context, 'Immagine salvata');
    } catch (e) {
      if (mounted) showSnack(context, 'Immagine non salvata: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.stats;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 380),
          child: RepaintBoundary(
            key: _card,
            child: _SummaryCard(stats: s),
          ),
        ),
        const SizedBox(height: 20),
        // Its own taps: not "next page".
        GestureDetector(
          onTapUp: (_) {},
          child: FilledButton.icon(
            style: FilledButton.styleFrom(shape: const RoundedRectangleBorder()),
            onPressed: _save,
            icon: const Icon(Icons.download_outlined),
            label: const Text('Salva immagine'),
          ),
        ),
      ],
    );
  }
}

/// The card: red like the brand, the record of the year in the middle with
/// its grooves spreading over the whole card.
class _SummaryCard extends StatelessWidget {
  const _SummaryCard({required this.stats});
  final WrappedStats stats;

  @override
  Widget build(BuildContext context) {
    final s = stats;
    Widget list(String title, List<String> items, String side) => Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: _mono(10, Colors.white70)),
          const SizedBox(height: 8),
          for (final (i, item) in items.indexed)
            Padding(
              padding: const EdgeInsets.only(bottom: 5),
              child: Row(
                children: [
                  SizedBox(
                    width: 24,
                    child: Text('$side${i + 1}', style: _mono(10, Colors.white60)),
                  ),
                  Expanded(
                    child: Text(
                      item,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
    final cover = s.topAlbums.firstOrNull?.song ?? s.topSongs.firstOrNull?.song;
    return ClipRect(
      child: CustomPaint(
        painter: const _CardGroovesPainter(),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(22, 20, 22, 18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'LIVEPLAYER WRAPPED',
                      maxLines: 1,
                      overflow: TextOverflow.fade,
                      softWrap: false,
                      style: _mono(11, LpColors.textPrimary),
                    ),
                  ),
                  Text(_year(s).toUpperCase(), style: _mono(11, LpColors.textPrimary)),
                ],
              ),
              const SizedBox(height: 18),
              DecoratedBox(
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.45),
                      blurRadius: 24,
                      offset: const Offset(4, 8),
                    ),
                  ],
                ),
                child: VinylDisc(song: cover, size: 176, spinning: false),
              ),
              const SizedBox(height: 18),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  '${_thousands(s.minutes)} minuti',
                  style: _big(36).copyWith(letterSpacing: 0),
                ),
              ),
              const SizedBox(height: 4),
              Text(
                '${_thousands(s.plays)} ascolti · ${s.songCount} brani · ${s.artistCount} artisti',
                style: const TextStyle(color: Colors.white70, fontSize: 13),
              ),
              const SizedBox(height: 18),
              Container(height: 1, color: Colors.white24),
              const SizedBox(height: 14),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  list('LATO A · ARTISTI', [for (final a in s.topArtists) a.name], 'A'),
                  const SizedBox(width: 16),
                  list('LATO B · BRANI', [for (final t in s.topSongs) t.title], 'B'),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CardGroovesPainter extends CustomPainter {
  const _CardGroovesPainter();

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = LpColors.accent);
    // Centred on the record of the card.
    final c = Offset(size.width / 2, 20 + 18 + 18 + 88);
    final groove = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    for (var r = 96.0; r < size.longestSide; r += 7) {
      groove.color = Colors.black.withValues(alpha: (r ~/ 7) % 3 == 0 ? 0.14 : 0.07);
      canvas.drawCircle(c, r, groove);
    }
  }

  @override
  bool shouldRepaint(_CardGroovesPainter old) => false;
}

/// The Home entry: "Il tuo 2026 finora", shown once there is something to
/// tell.
class WrappedBanner extends ConsumerWidget {
  const WrappedBanner({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final year = DateTime.now().year;
    final stats = ref.watch(wrappedProvider(year)).value;
    if (stats == null) return const SizedBox.shrink();
    final top = stats.topArtists.firstOrNull;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
      child: Material(
        color: LpColors.accent,
        child: InkWell(
          onTap: () => openWrapped(context, stats),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              children: [
                VinylDisc(song: top?.song, size: 64, spinning: true),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('WRAPPED', style: _kicker.copyWith(color: LpColors.textPrimary)),
                      const SizedBox(height: 4),
                      Text('Il tuo ${_year(stats)}', style: _big(22).copyWith(letterSpacing: 0)),
                      const SizedBox(height: 2),
                      Text(
                        [
                          '${_thousands(stats.minutes)} minuti',
                          if (top != null) '${top.name} in cima',
                        ].join(' · '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: LpColors.textPrimary),
                      ),
                    ],
                  ),
                ),
                const Icon(Icons.chevron_right),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
