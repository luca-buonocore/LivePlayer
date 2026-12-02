import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/format.dart';
import '../../core/layout.dart';
import '../../core/theme.dart';
import '../../widgets/cover_color.dart';
import '../../widgets/turntable.dart';
import '../../widgets/song_actions.dart';
import '../queue/queue_screen.dart';
import '../queue/queue_state.dart';
import 'equalizer_sheet.dart';
import 'player_controller.dart';
import '../../widgets/like_button.dart';
import '../../widgets/lp_icons.dart';

/// Opens the player at once, record and sleeve already in place: no
/// transition (only the record spins).
void openPlayerScreen(BuildContext context) {
  Navigator.of(context, rootNavigator: true).push(
    PageRouteBuilder<void>(
      transitionDuration: Duration.zero,
      reverseTransitionDuration: Duration.zero,
      pageBuilder: (_, _, _) => const PlayerScreen(),
    ),
  );
}

/// Full-screen "now playing" view.
class PlayerScreen extends ConsumerWidget {
  const PlayerScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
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
                      // Swipe the record to change song.
                      Widget stage(double width, double disc) => GestureDetector(
                        onHorizontalDragEnd: (d) {
                          final v = d.primaryVelocity ?? 0;
                          if (v < -400 && queue.hasNext) skip(true);
                          if (v > 400) skip(false);
                        },
                        child: RecordStage(
                          song: song,
                          width: width,
                          disc: disc,
                          playing: playing,
                          heroTag: 'lp-cover',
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
                                tooltip: 'Casuale',
                                icon: LpIcon(
                                  LpGlyph.shuffle,
                                  color: queue.shuffle
                                      ? LpColors.textPrimary
                                      : LpColors.textSecondary.withValues(alpha: 0.55),
                                ),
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
                                icon: LpIcon(
                                  queue.repeat == QueueRepeat.one
                                      ? LpGlyph.repeatOne
                                      : LpGlyph.repeat,
                                  color: queue.repeat == QueueRepeat.off
                                      ? LpColors.textSecondary.withValues(alpha: 0.55)
                                      : LpColors.textPrimary,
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
                      final info = Container(
                        constraints: const BoxConstraints(maxWidth: 640),
                        padding: const EdgeInsets.symmetric(horizontal: 24),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [title, const SizedBox(height: 16), controls],
                        ),
                      );
                      if (wide) {
                        final half = constraints.maxWidth / 2;
                        return Row(
                          children: [
                            SizedBox(
                              width: half,
                              child: Center(
                                child: stage(
                                  half,
                                  RecordStage.discFor(half * 0.85, constraints.maxHeight * 0.75),
                                ),
                              ),
                            ),
                            Expanded(child: Center(child: info)),
                          ],
                        );
                      }
                      // A phone: a big record cut by the screen edge, the
                      // title over its faded bottom, the controls below.
                      return Column(
                        children: [
                          Expanded(
                            child: GestureDetector(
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
