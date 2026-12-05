import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app.dart' show currentTabNavigator;
import '../../core/format.dart';
import '../../data/db/database.dart' show Song;
import '../../core/layout.dart';
import '../../core/theme.dart';
import '../../widgets/cover_color.dart';
import '../../widgets/disc_flight.dart';
import '../../widgets/sleeve.dart' show albumFromPlayerRoute;
import '../../widgets/turntable.dart';
import '../../widgets/song_actions.dart';
import '../library/album_screen.dart';
import '../library/library_logic.dart' show albumKey;
import '../queue/queue_screen.dart';
import '../queue/queue_state.dart';
import 'disc_scrubber.dart';
import 'equalizer_sheet.dart';
import 'lyrics.dart';
import 'player_controller.dart';
import '../../widgets/like_button.dart';
import '../../widgets/lp_icons.dart';
import '../../widgets/toggle_icon.dart';

/// Opens the player at once, record and sleeve already in place: no
/// transition (only the record spins). Closing, it slides down out of view.
void openPlayerScreen(BuildContext context) {
  Navigator.of(context, rootNavigator: true).push(PlayerRoute());
}

/// The player's page: in at once, out sliding down. [closeAtOnce] skips the
/// slide (when the record goes to its album page instead).
class PlayerRoute extends PageRoute<void> {
  PlayerRoute();

  static const _out = Duration(milliseconds: 320);

  @override
  Duration get transitionDuration => _out;

  @override
  Duration get reverseTransitionDuration => _out;

  /// Closes without the slide.
  void closeAtOnce() {
    controller?.reverseDuration = Duration.zero;
    navigator?.removeRoute(this);
  }

  @override
  bool get opaque => true;

  @override
  Color? get barrierColor => null;

  @override
  String? get barrierLabel => null;

  @override
  bool get maintainState => true;

  @override
  Widget buildPage(BuildContext context, Animation<double> animation, Animation<double> _) =>
      // The controller, not [animation]: while the hero controller measures
      // the page offstage, [animation] reads as completed and the record
      // would fly in on its own, after the sleeve.
      _HeroesOffWhileLeaving(animation: controller ?? animation, child: const PlayerScreen());

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    // Up from the bottom on the way in, down on the way out.
    return SlideTransition(
      position: Tween(
        begin: const Offset(0, 1),
        end: Offset.zero,
      ).animate(CurvedAnimation(parent: animation, curve: Curves.easeOutCubic)),
      child: child,
    );
  }
}

/// The record does not fly between the mini player and the player: the
/// whole page slides up and down with it.
class _HeroesOffWhileLeaving extends StatefulWidget {
  const _HeroesOffWhileLeaving({required this.animation, required this.child});

  final Animation<double> animation;
  final Widget child;

  @override
  State<_HeroesOffWhileLeaving> createState() => _HeroesOffWhileLeavingState();
}

class _HeroesOffWhileLeavingState extends State<_HeroesOffWhileLeaving> {
  @override
  void initState() {
    super.initState();
    widget.animation.addStatusListener(_changed);
  }

  @override
  void dispose() {
    widget.animation.removeStatusListener(_changed);
    super.dispose();
  }

  void _changed(AnimationStatus _) => setState(() {});

  @override
  Widget build(BuildContext context) =>
      HeroMode(enabled: widget.animation.status == AnimationStatus.completed, child: widget.child);
}

/// Tapping the record opens its album: the player closes at once and the
/// record flies into the album's sleeve ([DiscFlight]).
void _openAlbumOf(BuildContext context, Song song, GlobalKey disc, double labelFraction) {
  final key = albumKey(song);
  final box = disc.currentContext?.findRenderObject() as RenderBox?;
  final tabs = currentTabNavigator?.call();
  if (key == null || box == null || !box.hasSize || tabs == null) return;
  DiscFlight.start(
    Overlay.of(context, rootOverlay: true),
    albumKey: key,
    song: song,
    from: box.localToGlobal(Offset.zero) & box.size,
    fromLabel: labelFraction,
  );
  final route = ModalRoute.of(context);
  if (route is PlayerRoute) {
    route.closeAtOnce();
  } else {
    Navigator.of(context).pop();
  }
  // Already on that album's page (opened, then the player over it): the new
  // page takes its place, so one back leaves the album.
  Route<dynamic>? top;
  tabs.popUntil((r) {
    top = r;
    return true;
  });
  tabs.push(albumFromPlayerRoute(AlbumScreen(albumKey: key)));
  final previous = top;
  if (previous != null && !previous.isFirst && AlbumScreen.shownIn[previous] == key) {
    tabs.removeRoute(previous);
  }
}

/// Full-screen "now playing" view.
class PlayerScreen extends ConsumerStatefulWidget {
  const PlayerScreen({super.key});

  @override
  ConsumerState<PlayerScreen> createState() => _PlayerScreenState();
}

class _PlayerScreenState extends ConsumerState<PlayerScreen> {
  final _disc = GlobalKey();

  /// Whether the last song shown had lyrics (the layout while the next
  /// song's load). Kept between openings.
  static bool _hadLyrics = false;

  @override
  Widget build(BuildContext context) {
    final queue = ref.watch(playerControllerProvider);
    final song = queue.current?.item;
    final controller = ref.read(playerControllerProvider.notifier);
    final playing = ref.watch(playerStateProvider).value?.playing ?? false;
    final coverPath = song?.coverPath;
    final tint = coverPath == null ? null : ref.watch(coverColorProvider(coverPath)).value;

    void play() {
      HapticFeedback.lightImpact();
      controller.togglePlay();
    }

    void skip(bool forward) {
      HapticFeedback.selectionClick();
      forward ? controller.next() : controller.previous();
    }

    return TintedBackground(
      color: tint,
      // Drag down anywhere to close, like a sheet.
      child: GestureDetector(
        onVerticalDragEnd: (d) {
          if ((d.primaryVelocity ?? 0) > 500) Navigator.of(context).pop();
        },
        child: Scaffold(
          backgroundColor: Colors.transparent,
          appBar: AppBar(
            backgroundColor: Colors.transparent,
            surfaceTintColor: Colors.transparent,
            leading: IconButton(
              tooltip: 'Chiudi',
              icon: const Icon(Icons.keyboard_arrow_down_outlined, size: 32),
              onPressed: () => Navigator.of(context).pop(),
            ),
            title: const Text(
              'IN RIPRODUZIONE',
              style: TextStyle(
                fontFamily: LpFonts.label,
                fontSize: 12,
                letterSpacing: 1.4,
                fontWeight: FontWeight.w700,
                color: LpColors.textSecondary,
              ),
            ),
            centerTitle: true,
            actions: [
              if (song != null)
                IconButton(
                  tooltip: 'Altro',
                  icon: const Icon(Icons.more_horiz_outlined),
                  onPressed: () => showSongActions(context, ref, song),
                ),
            ],
          ),
          body: song == null
              ? const Center(child: Text('Niente in riproduzione'))
              : SafeArea(
                  top: false,
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      // A computer window: the record on the left, the song
                      // and the controls on the right.
                      final wide =
                          constraints.maxWidth >= wideLayoutWidth &&
                          constraints.maxWidth > constraints.maxHeight * 1.2;
                      // Turn the record by hand: the song goes forward/back.
                      Widget turnable(Widget disc, double size) =>
                          DiscScrubber(songId: song.id, size: size, child: disc);
                      // Swipe the record to change song.
                      Widget stage(double width, double disc) => GestureDetector(
                        onTap: () => _openAlbumOf(context, song, _disc, RecordStage.labelFraction),
                        onHorizontalDragEnd: (d) {
                          final v = d.primaryVelocity ?? 0;
                          if (v < -400 && queue.hasNext) skip(true);
                          if (v > 400) skip(false);
                        },
                        child: MouseRegion(
                          cursor: albumKey(song) == null
                              ? MouseCursor.defer
                              : SystemMouseCursors.click,
                          child: RecordStage(
                            song: song,
                            width: width,
                            disc: disc,
                            playing: playing,
                            heroTag: 'lp-cover',
                            discKey: _disc,
                            wrapDisc: turnable,
                          ),
                        ),
                      );
                      final title = AnimatedSwitcher(
                        duration: const Duration(milliseconds: 250),
                        layoutBuilder: (current, previous) => Stack(
                          alignment: Alignment.centerLeft,
                          children: [...previous, ?current],
                        ),
                        child: SizedBox(
                          key: ValueKey(song.id),
                          width: double.infinity,
                          child: Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      song.title,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontFamily: LpFonts.display,
                                        fontSize: 22,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                    const SizedBox(height: 4),
                                    Text(
                                      [song.artist, ?song.album].join(' · '),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontSize: 16,
                                        color: LpColors.textSecondary,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              LikeButton(songId: song.id, size: 30),
                            ],
                          ),
                        ),
                      );
                      final controls = Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const SeekBar(),
                          const SizedBox(height: 8),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              IconButton(
                                tooltip: queue.shuffle ? 'Casuale: sì' : 'Casuale: no',
                                icon: ToggleIcon(LpGlyph.shuffle, on: queue.shuffle),
                                onPressed: controller.toggleShuffle,
                              ),
                              IconButton(
                                tooltip: 'Precedente',
                                iconSize: 40,
                                icon: const Icon(Icons.skip_previous_outlined),
                                onPressed: () => skip(false),
                              ),
                              _PlayButton(playing: playing, onPressed: play),
                              IconButton(
                                tooltip: 'Successivo',
                                iconSize: 40,
                                icon: const Icon(Icons.skip_next_outlined),
                                onPressed: queue.hasNext ? () => skip(true) : null,
                              ),
                              IconButton(
                                tooltip: switch (queue.repeat) {
                                  QueueRepeat.off => 'Ripeti: no',
                                  QueueRepeat.all => 'Ripeti: tutto',
                                  QueueRepeat.one => 'Ripeti: brano',
                                },
                                icon: ToggleIcon(
                                  queue.repeat == QueueRepeat.one
                                      ? LpGlyph.repeatOne
                                      : LpGlyph.repeat,
                                  on: queue.repeat != QueueRepeat.off,
                                ),
                                onPressed: controller.cycleRepeat,
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          Row(
                            children: [
                              // The tone knobs (bass, mids, treble).
                              IconButton(
                                tooltip: 'Suono',
                                icon: KnobIcon(),
                                onPressed: () => showEqualizer(context),
                              ),
                              const Spacer(),
                              IconButton(
                                tooltip: 'Coda',
                                icon: const LpIcon(LpGlyph.queue),
                                onPressed: () => Navigator.of(context).push(
                                  MaterialPageRoute<void>(builder: (_) => const QueueScreen()),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),
                        ],
                      );
                      if (wide) {
                        // A computer window: the record a little up, the
                        // song and its controls under it; the lyrics on the
                        // right, when there are any (else the record and
                        // controls stay in the middle).
                        final half = constraints.maxWidth / 2;
                        // While they load (rarely: they are fetched as the
                        // song starts) the layout stays as it was, so the
                        // page never shows up in two steps.
                        final lyrics = ref.watch(lyricsProvider(lyricsQueryOf(song)));
                        if (!lyrics.isLoading) _hadLyrics = lyrics.value != null;
                        final hasLyrics = _hadLyrics;
                        const controlsHeight = 250.0;
                        final disc = RecordStage.discFor(
                          half * 0.8,
                          constraints.maxHeight - controlsHeight - 48,
                        );
                        final left = SizedBox(
                          width: half,
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              stage(half, disc),
                              const SizedBox(height: 20),
                              Container(
                                constraints: const BoxConstraints(maxWidth: 560),
                                padding: const EdgeInsets.symmetric(horizontal: 24),
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [title, const SizedBox(height: 12), controls],
                                ),
                              ),
                            ],
                          ),
                        );
                        return Stack(
                          children: [
                            AnimatedAlign(
                              duration: const Duration(milliseconds: 450),
                              curve: Curves.easeInOutCubic,
                              alignment: hasLyrics ? Alignment.centerLeft : Alignment.center,
                              child: left,
                            ),
                            Positioned(
                              left: half,
                              right: 0,
                              top: 0,
                              bottom: 0,
                              child: AnimatedOpacity(
                                duration: const Duration(milliseconds: 450),
                                opacity: hasLyrics ? 1 : 0,
                                child: Padding(
                                  padding: const EdgeInsets.fromLTRB(16, 8, 48, 24),
                                  child: LyricsView(song: song),
                                ),
                              ),
                            ),
                          ],
                        );
                      }
                      // A phone: a big record cut by the screen edge, the
                      // title over its faded bottom, the controls below.
                      return Column(
                        children: [
                          Expanded(
                            child: GestureDetector(
                              onTap: () =>
                                  _openAlbumOf(context, song, _disc, HalfDiscStage.labelFraction),
                              onHorizontalDragEnd: (d) {
                                final v = d.primaryVelocity ?? 0;
                                if (v < -400 && queue.hasNext) skip(true);
                                if (v > 400) skip(false);
                              },
                              child: HalfDiscStage(
                                song: song,
                                playing: playing,
                                heroTag: 'lp-cover',
                                caption: title,
                                discKey: _disc,
                                wrapDisc: turnable,
                              ),
                            ),
                          ),
                          const SizedBox(height: 12),
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 24),
                            child: controls,
                          ),
                        ],
                      );
                    },
                  ),
                ),
        ),
      ),
    );
  }
}

class _PlayButton extends StatelessWidget {
  const _PlayButton({required this.playing, required this.onPressed});
  final bool playing;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    // The button is the record itself: white, with the red label.
    return Material(
      color: Colors.transparent,
      shape: const CircleBorder(),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onPressed,
        child: SizedBox.square(
          dimension: 80,
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 180),
            transitionBuilder: (child, animation) =>
                ScaleTransition(scale: animation, child: child),
            child: LpIcon(
              playing ? LpGlyph.pause : LpGlyph.play,
              key: ValueKey(playing),
              size: 80,
              color: LpColors.textPrimary,
              semanticLabel: playing ? 'Pausa' : 'Riproduci',
            ),
          ),
        ),
      ),
    );
  }
}

/// Seek slider that does not fight the position stream while dragging.
/// [inline]: one row with the times at the sides (the PC player bar);
/// otherwise the times go below.
class SeekBar extends ConsumerStatefulWidget {
  const SeekBar({super.key, this.inline = false});

  final bool inline;

  @override
  ConsumerState<SeekBar> createState() => _SeekBarState();
}

class _SeekBarState extends ConsumerState<SeekBar> {
  double? _dragValueMs;

  @override
  Widget build(BuildContext context) {
    final position = ref.watch(positionProvider).value ?? Duration.zero;
    final duration = ref.watch(durationProvider).value ?? Duration.zero;
    final maxMs = duration.inMilliseconds.toDouble();
    final valueMs = (_dragValueMs ?? position.inMilliseconds.toDouble()).clamp(
      0.0,
      maxMs > 0 ? maxMs : 0.0,
    );
    const timeStyle = TextStyle(
      fontFamily: LpFonts.label,
      fontSize: 12,
      color: LpColors.textSecondary,
      fontFeatures: [FontFeature.tabularFigures()],
    );

    final slider = SliderTheme(
      data: SliderTheme.of(context)
          .copyWith(overlayShape: const RoundSliderOverlayShape(overlayRadius: 14)),
      child: Slider(
        min: 0,
        max: maxMs > 0 ? maxMs : 1,
        value: maxMs > 0 ? valueMs : 0,
        onChanged: maxMs > 0 ? (v) => setState(() => _dragValueMs = v) : null,
        onChangeEnd: (v) async {
          await ref.read(playerControllerProvider.notifier).seek(Duration(milliseconds: v.round()));
          if (mounted) setState(() => _dragValueMs = null);
        },
      ),
    );
    final elapsed = Text(formatDuration(Duration(milliseconds: valueMs.round())), style: timeStyle);
    final total = Text(formatDuration(duration), style: timeStyle);
    if (widget.inline) {
      return Row(
        children: [
          elapsed,
          Expanded(child: slider),
          total,
        ],
      );
    }
    return Column(
      children: [
        slider,
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [elapsed, total]),
        ),
      ],
    );
  }
}
