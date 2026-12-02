import 'dart:async';
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme.dart';
import '../../providers.dart';
import '../../widgets/cover_art.dart';
import '../../widgets/dialogs.dart';
import '../../widgets/vinyl_disc.dart';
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
class WrappedScreen extends StatefulWidget {
  const WrappedScreen({super.key, required this.stats, this.initialPage = 0});

  final WrappedStats stats;
  final int initialPage;

  @override
  State<WrappedScreen> createState() => _WrappedScreenState();
}

class _WrappedScreenState extends State<WrappedScreen> {
  late final _pages = _buildPages(widget.stats);
  late final _controller = PageController(initialPage: widget.initialPage);
  late int _page = widget.initialPage;
  final _focus = FocusNode();

  @override
  void dispose() {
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

  List<Widget> _buildPages(WrappedStats s) => [
    _IntroPage(stats: s),
    _MinutesPage(stats: s),
    if (s.topArtists.isNotEmpty) _ArtistPage(stats: s),
    _TopSongsPage(stats: s),
    if (s.topAlbums.isNotEmpty) _AlbumPage(stats: s),
    _TimePage(stats: s),
    if (s.discovered > 0) _DiscoveredPage(stats: s),
    _SummaryPage(stats: s),
  ];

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
          PageView(
            controller: _controller,
            onPageChanged: (p) => setState(() => _page = p),
            children: [
              for (final (i, page) in _pages.indexed)
                // A tap on the left third goes back, anywhere else forward.
                LayoutBuilder(
                  builder: (context, c) => GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTapUp: (d) => _go(d.localPosition.dx < c.maxWidth / 3 ? -1 : 1),
                    child: _PageFrame(active: i == _page, child: page),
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
            constraints: const BoxConstraints(maxWidth: 560),
            child: Padding(padding: const EdgeInsets.fromLTRB(28, 56, 28, 28), child: child),
          ),
        ),
      ),
    ),
  );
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

const _body = TextStyle(fontSize: 17, height: 1.4, color: LpColors.textSecondary);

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

// -- the pages ------------------------------------------------------------------------

class _IntroPage extends StatelessWidget {
  const _IntroPage({required this.stats});
  final WrappedStats stats;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisAlignment: MainAxisAlignment.center,
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      const Text('LIVEPLAYER WRAPPED', style: _kicker),
      const SizedBox(height: 16),
      Text('Il tuo', style: _big(44)),
      Text('${stats.year}', style: _big(120).copyWith(color: LpColors.accentBright)),
      if (stats.partial) Text('finora', style: _big(44)),
      const SizedBox(height: 28),
      const Text('Un anno di dischi, giro dopo giro.\nTocca per andare avanti.', style: _body),
    ],
  );
}

class _MinutesPage extends StatelessWidget {
  const _MinutesPage({required this.stats});
  final WrappedStats stats;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisAlignment: MainAxisAlignment.center,
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text('NEL ${_year(stats).toUpperCase()} HAI ASCOLTATO', style: _kicker),
      const SizedBox(height: 18),
      FittedBox(
        fit: BoxFit.scaleDown,
        alignment: Alignment.centerLeft,
        child: Text(_thousands(stats.minutes), style: _big(110)),
      ),
      Text('minuti di musica', style: _big(34)),
      const SizedBox(height: 28),
      Text(
        '${_thousands(stats.plays)} ascolti, ${stats.songCount} brani diversi '
        'di ${stats.artistCount} artisti.',
        style: _body,
      ),
    ],
  );
}

class _ArtistPage extends StatelessWidget {
  const _ArtistPage({required this.stats});
  final WrappedStats stats;

  @override
  Widget build(BuildContext context) {
    final top = stats.topArtists.first;
    return LayoutBuilder(
      builder: (context, c) => Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text("IL TUO ARTISTA DELL'ANNO", style: _kicker),
          const SizedBox(height: 24),
          Center(
            child: VinylDisc(
              song: top.song,
              size: (c.maxWidth * 0.78).clamp(160.0, 320.0),
              spinning: true,
            ),
          ),
          const SizedBox(height: 28),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(top.name, style: _big(56)),
          ),
          const SizedBox(height: 10),
          Text('${_duration(top.ms)} insieme, ${top.plays} ascolti.', style: _body),
        ],
      ),
    );
  }
}

class _TopSongsPage extends StatelessWidget {
  const _TopSongsPage({required this.stats});
  final WrappedStats stats;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisAlignment: MainAxisAlignment.center,
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      const Text('I TUOI BRANI PIÙ ASCOLTATI', style: _kicker),
      const SizedBox(height: 22),
      for (final (i, s) in stats.topSongs.indexed)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Row(
            children: [
              SizedBox(
                width: 40,
                child: Text(
                  '${i + 1}',
                  style: _big(30).copyWith(color: i == 0 ? LpColors.accentBright : null),
                ),
              ),
              VinylDisc(song: s.song, size: 58, spinning: i == 0),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      s.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
                    ),
                    Text(
                      '${s.artist} · ${s.plays} ${s.plays == 1 ? 'ascolto' : 'ascolti'}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: LpColors.textSecondary),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
    ],
  );
}

class _AlbumPage extends StatelessWidget {
  const _AlbumPage({required this.stats});
  final WrappedStats stats;

  @override
  Widget build(BuildContext context) {
    final album = stats.topAlbums.first;
    return LayoutBuilder(
      builder: (context, c) {
        final side = (c.maxWidth * 0.62).clamp(150.0, 280.0);
        return Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text("L'ALBUM DELL'ANNO", style: _kicker),
            const SizedBox(height: 24),
            // The sleeve with the record pulled halfway out.
            SizedBox(
              height: side,
              width: side * 1.45,
              child: Stack(
                children: [
                  Positioned(
                    left: side * 0.45,
                    child: VinylDisc(song: album.song, size: side, spinning: true),
                  ),
                  CoverArt(song: album.song, size: side, radius: 0),
                ],
              ),
            ),
            const SizedBox(height: 26),
            Text(album.name, maxLines: 2, overflow: TextOverflow.ellipsis, style: _big(40)),
            const SizedBox(height: 8),
            Text('${album.artist} · ${_duration(album.ms)} di ascolto', style: _body),
          ],
        );
      },
    );
  }
}

class _TimePage extends StatelessWidget {
  const _TimePage({required this.stats});
  final WrappedStats stats;

  @override
  Widget build(BuildContext context) {
    final d = stats.recordDay;
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('IL TUO MESE', style: _kicker),
        const SizedBox(height: 16),
        Text(
          monthNames[stats.busiestMonth][0].toUpperCase() +
              monthNames[stats.busiestMonth].substring(1),
          style: _big(72).copyWith(color: LpColors.accentBright),
        ),
        const SizedBox(height: 8),
        Text('${_duration(stats.busiestMonthMs)} di musica in un mese.', style: _body),
        const SizedBox(height: 44),
        const Text('IL GIORNO RECORD', style: _kicker),
        const SizedBox(height: 12),
        Text('${d.day} ${monthNames[d.month]}', style: _big(48)),
        const SizedBox(height: 8),
        Text('${_duration(stats.recordDayMs)} senza fermarti (quasi).', style: _body),
      ],
    );
  }
}

class _DiscoveredPage extends StatelessWidget {
  const _DiscoveredPage({required this.stats});
  final WrappedStats stats;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisAlignment: MainAxisAlignment.center,
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      const Text('NUOVI DISCHI NELLA PILA', style: _kicker),
      const SizedBox(height: 18),
      Text('${stats.discovered}', style: _big(120)),
      Text(stats.discovered == 1 ? 'brano nuovo' : 'brani nuovi', style: _big(40)),
      const SizedBox(height: 24),
      Text('Aggiunti alla libreria nel ${stats.year} e già ascoltati.', style: _body),
    ],
  );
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
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        RepaintBoundary(
          key: _card,
          child: _SummaryCard(stats: s),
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

class _SummaryCard extends StatelessWidget {
  const _SummaryCard({required this.stats});
  final WrappedStats stats;

  @override
  Widget build(BuildContext context) {
    final s = stats;
    Widget list(String title, List<String> items) => Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // White on the red card: red would not read.
          Text(title, style: _kicker.copyWith(fontSize: 11, color: Colors.white70)),
          const SizedBox(height: 8),
          for (final (i, item) in items.indexed)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Text(
                '${i + 1}  $item',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
              ),
            ),
        ],
      ),
    );
    final cover = s.topAlbums.firstOrNull?.song ?? s.topSongs.firstOrNull?.song;
    return Container(
      color: LpColors.accent,
      padding: const EdgeInsets.all(22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (cover != null) ...[
                CoverArt(song: cover, size: 110, radius: 0),
                const SizedBox(width: 16),
              ],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'LIVEPLAYER WRAPPED',
                      style: _kicker.copyWith(color: LpColors.textPrimary, fontSize: 11),
                    ),
                    const SizedBox(height: 6),
                    Text(_year(s), style: _big(34)),
                    const SizedBox(height: 6),
                    Text(
                      '${_thousands(s.minutes)} minuti',
                      style: _big(22).copyWith(letterSpacing: 0),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 20),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              list('ARTISTI', [for (final a in s.topArtists) a.name]),
              const SizedBox(width: 16),
              list('BRANI', [for (final t in s.topSongs) t.title]),
            ],
          ),
        ],
      ),
    );
  }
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
