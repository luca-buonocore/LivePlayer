import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme.dart';
import '../../providers.dart';
import '../../widgets/dialogs.dart';
import '../../widgets/vinyl_disc.dart';
import '../player/equalizer.dart';
import '../player/player_controller.dart' show audioPlayerProvider;
import 'wrapped_music.dart';
import 'wrapped_pages.dart';
import 'wrapped_press.dart';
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
/// the right arrow, or swipe) for the next page, the left side (or arrow) to
/// go back. Every page plays its song ([WrappedMusic]); what it draws is in
/// [WrappedPages].
class WrappedScreen extends ConsumerStatefulWidget {
  const WrappedScreen({super.key, required this.stats, this.initialPage = 0});

  final WrappedStats stats;
  final int initialPage;

  @override
  ConsumerState<WrappedScreen> createState() => _WrappedScreenState();
}

/// The page before and the one coming, as pictures, while one gives way to
/// the other.
class _Passage {
  _Passage({required this.old, required this.next, required this.kind, required this.start});

  final ui.Image old;
  final ui.Image next;
  final int kind;
  final double start;

  static const seconds = 0.62;

  void dispose() {
    old.dispose();
    next.dispose();
  }
}

class _WrappedScreenState extends ConsumerState<WrappedScreen> with SingleTickerProviderStateMixin {
  late final _press = WrappedPress(widget.stats);
  late final _drawing = WrappedPages(_press);
  late final _pages = _drawing.build();
  late int _page = widget.initialPage;
  final _focus = FocusNode();
  late final WrappedMusic _music;
  late final AppLifecycleListener _lifecycle;

  /// Seconds since the recap was opened; every frame is drawn from it.
  final _clock = ValueNotifier(0.0);
  late final Ticker _ticker;

  /// When the current page came up.
  double _since = 0;

  /// How much of it was discovered, and when the last time.
  int _step = 0;
  double _stepSince = 0;

  /// The finger or the mouse on the screen; the drawing goes after it.
  Offset? _finger;
  Offset? _touch;
  _Passage? _passage;

  /// Where each page is drawn; known after the first layout.
  ({Size size, double ratio, _Frame frame})? _room;

  bool get _still => MediaQuery.maybeDisableAnimationsOf(context) ?? false;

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
    unawaited(_music.show(_pages[_page].songsAt(0)));
    unawaited(_prepare());
    _ticker = createTicker((elapsed) {
      final finger = _finger;
      if (finger != null) _touch = Offset.lerp(_touch ?? finger, finger, 0.22);
      _clock.value = elapsed.inMicroseconds / 1e6;
      final passage = _passage;
      if (passage != null && _clock.value - passage.start >= _Passage.seconds) {
        _passage = null;
        passage.dispose();
      }
    });
    unawaited(_ticker.start());
  }

  /// Reads the covers, then prints the sheets of every page, one a frame:
  /// turning the page finds them ready.
  Future<void> _prepare() async {
    await _press.load(ref.read(appPathsProvider).absolute);
    for (final page in _pages) {
      await SchedulerBinding.instance.endOfFrame;
      final room = _room;
      if (!mounted || room == null) return;
      WrappedPress.print(
        room.size,
        density: 0.05,
        (c) => room.frame.draw(c, page, 4, step: page.steps),
      ).dispose();
    }
  }

  @override
  void dispose() {
    unawaited(_music.close());
    _lifecycle.dispose();
    _ticker.dispose();
    _clock.dispose();
    _passage?.dispose();
    _press.dispose();
    _focus.dispose();
    super.dispose();
  }

  /// With animations off in the system: every page as it ends up.
  double get _age => _still ? 8 : _clock.value - _since;

  /// A tap: first what is left to discover here, then the next page.
  void _forward() {
    final page = _pages[_page];
    if (_step >= page.steps) {
      _go(1);
      return;
    }
    if (_passage != null) return; // not seen yet
    unawaited(HapticFeedback.mediumImpact());
    setState(() {
      _step++;
      _stepSince = _clock.value;
    });
    unawaited(_music.show(page.songsAt(_step)));
  }

  void _go(int delta) {
    final to = _page + delta;
    if (to < 0) return;
    if (to >= _pages.length) {
      Navigator.of(context).pop();
      return;
    }
    // Going back, the page is as it was left.
    final step = delta < 0 ? _pages[to].steps : 0;
    final room = _room;
    _passage?.dispose();
    _passage = null;
    if (room != null && !_still) {
      // Enough to look sharp while it moves, and light on a big window.
      final density = math.min(room.ratio, 1600 / room.size.longestSide);
      ui.Image picture(int page, double age, int step) => WrappedPress.print(
        room.size,
        density: density,
        (c) => room.frame.draw(c, _pages[page], age, step: step, stepAge: 8),
      );
      _passage = _Passage(
        old: picture(_page, _age, _step),
        next: picture(to, 0.001, step),
        kind: math.min(_page, to),
        start: _clock.value,
      );
    }
    setState(() {
      _page = to;
      _since = _clock.value + (_passage == null ? 0 : _Passage.seconds);
      _step = step;
      _stepSince = _since - 8;
      _touch = null;
      _finger = null;
    });
    unawaited(_music.show(_pages[to].songsAt(step)));
  }

  void _paint(Canvas canvas, Size size) {
    final passage = _passage;
    if (passage != null) {
      final k = ((_clock.value - passage.start) / _Passage.seconds).clamp(0.0, 1.0);
      drawPassage(canvas, size, k, passage.old, passage.next, passage.kind);
    } else {
      _room?.frame.draw(
        canvas,
        _pages[_page],
        math.max(0.001, _age),
        step: _step,
        stepAge: _still ? 8 : _clock.value - _stepSince,
        touch: _touch,
      );
    }
  }

  Future<void> _save() async {
    try {
      final picture = WrappedPress.print(WrappedPages.finaleSize, density: 4, _drawing.drawFinale);
      final png = await picture.toByteData(format: ui.ImageByteFormat.png);
      picture.dispose();
      if (png == null) return;
      final saved = await FilePicker.saveFile(
        dialogTitle: 'Salva Notes ${widget.stats.year}',
        fileName: 'LivePlayer Notes ${widget.stats.year}.png',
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
    final last = _page == _pages.length - 1;
    return Focus(
      focusNode: _focus,
      autofocus: true,
      onKeyEvent: (_, e) {
        if (e is! KeyDownEvent) return KeyEventResult.ignored;
        if (e.logicalKey == LogicalKeyboardKey.arrowRight ||
            e.logicalKey == LogicalKeyboardKey.space) {
          _forward();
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
        backgroundColor: Inks.black,
        body: Stack(
          fit: StackFit.expand,
          children: [
            Positioned.fill(
              child: LayoutBuilder(
                builder: (context, c) {
                  final size = c.biggest;
                  _room = (
                    size: size,
                    ratio: MediaQuery.devicePixelRatioOf(context),
                    frame: _Frame(size, MediaQuery.paddingOf(context)),
                  );
                  return Semantics(
                    label: _pages[_page].labelAt(_step),
                    child: Listener(
                      onPointerHover: (e) => _finger = e.localPosition,
                      onPointerMove: (e) => _finger = e.localPosition,
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        // A tap on the left third goes back, anywhere else forward.
                        onTapUp: (d) => d.localPosition.dx < size.width / 3 ? _go(-1) : _forward(),
                        onHorizontalDragEnd: (d) {
                          final speed = d.primaryVelocity ?? 0;
                          if (speed.abs() < (_pages[_page].follows ? 900 : 100)) return;
                          speed < 0 ? _forward() : _go(-1);
                        },
                        child: RepaintBoundary(
                          child: CustomPaint(
                            size: size,
                            painter: _PagePainter(_paint, Listenable.merge([_clock, _press])),
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
            Align(
              alignment: Alignment.topCenter,
              child: SafeArea(
                bottom: false,
                child: Row(
                  children: [
                    const SizedBox(width: 12),
                    for (var i = 0; i < _pages.length; i++) ...[
                      if (i > 0) const SizedBox(width: 4),
                      Expanded(
                        child: Container(
                          height: 7,
                          decoration: BoxDecoration(
                            color: i <= _page ? LpColors.textPrimary : const Color(0xFF6A6A6A),
                            border: Border.all(color: Inks.black, width: 1.5),
                          ),
                        ),
                      ),
                    ],
                    const SizedBox(width: 12),
                    ColoredBox(
                      color: Inks.black,
                      child: Row(
                        children: [
                          ValueListenableBuilder(
                            valueListenable: _music.muted,
                            builder: (context, muted, _) => IconButton(
                              tooltip: muted ? 'Attiva audio' : 'Silenzia',
                              icon: Icon(
                                muted ? Icons.volume_off_outlined : Icons.volume_up_outlined,
                              ),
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
                  ],
                ),
              ),
            ),
            if (last)
              SafeArea(
                child: Align(
                  alignment: Alignment.bottomCenter,
                  child: Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: FilledButton.icon(
                      style: FilledButton.styleFrom(
                        shape: const RoundedRectangleBorder(),
                        backgroundColor: Inks.black,
                        foregroundColor: LpColors.textPrimary,
                      ),
                      onPressed: _save,
                      icon: const Icon(Icons.download_outlined),
                      label: const Text('Salva immagine'),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// How the page sits on a screen: all of it below the buttons, and as much
/// background as there is around.
class _Frame {
  _Frame(Size size, EdgeInsets padding) {
    const first = 58.0; // nothing to read above this, on any page
    final top = padding.top + 48, bottom = size.height - padding.bottom / 2;
    _scale = math.max(
      0.05,
      math.min(size.width / pageWidth, (bottom - top) / (pageHeight - first)),
    );
    _origin = Offset(
      (size.width - pageWidth * _scale) / 2,
      (top + bottom) / 2 - (first + pageHeight) / 2 * _scale,
    );
    _view = Rect.fromLTWH(
      -_origin.dx / _scale,
      -_origin.dy / _scale,
      size.width / _scale,
      size.height / _scale,
    );
  }

  late final double _scale;
  late final Offset _origin;
  late final Rect _view;

  void draw(Canvas c, PressPage page, double age, {int step = 0, double? stepAge, Offset? touch}) {
    c
      ..save()
      ..translate(_origin.dx, _origin.dy)
      ..scale(_scale)
      ..clipRect(_view);
    page.draw(
      c,
      Stage(
        t: age,
        view: _view,
        step: step,
        stepT: stepAge,
        touch: touch == null ? null : (touch - _origin) / _scale,
      ),
    );
    c.restore();
  }
}

class _PagePainter extends CustomPainter {
  const _PagePainter(this.draw, Listenable repaint) : super(repaint: repaint);

  final void Function(Canvas canvas, Size size) draw;

  @override
  void paint(Canvas canvas, Size size) => draw(canvas, size);

  @override
  bool shouldRepaint(_PagePainter old) => true;
}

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

String _year(WrappedStats s) => s.partial ? '${s.year} finora' : '${s.year}';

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
                      Text('NOTES', style: _kicker.copyWith(color: LpColors.textPrimary)),
                      const SizedBox(height: 4),
                      Text('Il tuo ${_year(stats)}', style: _big(22).copyWith(letterSpacing: 0)),
                      const SizedBox(height: 2),
                      Text(
                        [
                          '${thousands(stats.minutes)} minuti',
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
