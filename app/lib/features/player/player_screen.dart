import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/format.dart';
import '../../core/theme.dart';
import '../../widgets/cover_color.dart';
import '../../data/db/database.dart';
import '../../widgets/turntable.dart';
import '../../widgets/song_actions.dart';
import '../queue/queue_screen.dart';
import '../queue/queue_state.dart';
import 'player_controller.dart';

void openPlayerScreen(BuildContext context) {
  Navigator.of(context, rootNavigator: true).push(
    PageRouteBuilder<void>(
      transitionDuration: const Duration(milliseconds: 320),
      reverseTransitionDuration: const Duration(milliseconds: 260),
      pageBuilder: (_, _, _) => const PlayerScreen(),
      transitionsBuilder: (_, animation, _, child) => SlideTransition(
        position: Tween(
          begin: const Offset(0, 1),
          end: Offset.zero,
        ).animate(CurvedAnimation(parent: animation, curve: Curves.easeOutCubic)),
        child: child,
      ),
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
                fontFamily: LpFonts.display,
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
                      final coverSize = (constraints.maxWidth - 48).clamp(120.0, 420.0);
                      return Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 24),
                        child: Column(
                          children: [
                            const Spacer(),
                            // Swipe the record to change song.
                            GestureDetector(
                              onHorizontalDragEnd: (d) {
                                final v = d.primaryVelocity ?? 0;
                                if (v < -400 && queue.hasNext) skip(true);
                                if (v > 400) skip(false);
                              },
                              child: _PlayerTurntable(
                                song: song,
                                size: coverSize.clamp(120.0, constraints.maxHeight * 0.48),
                                playing: playing,
                              ),
                            ),
                            const Spacer(),
                            AnimatedSwitcher(
                              duration: const Duration(milliseconds: 250),
                              layoutBuilder: (current, previous) => Stack(
                                alignment: Alignment.centerLeft,
                                children: [...previous, ?current],
                              ),
                              child: SizedBox(
                                key: ValueKey(song.id),
                                width: double.infinity,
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
                            ),
                            const SizedBox(height: 16),
                            const _SeekBar(),
                            const SizedBox(height: 8),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                IconButton(
                                  tooltip: 'Casuale',
                                  icon: Icon(
                                    Icons.shuffle_outlined,
                                    color: queue.shuffle
                                        ? LpColors.accentBright
                                        : LpColors.textSecondary,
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
                                  icon: Icon(
                                    queue.repeat == QueueRepeat.one
                                        ? Icons.repeat_one_outlined
                                        : Icons.repeat_outlined,
                                    color: queue.repeat == QueueRepeat.off
                                        ? LpColors.textSecondary
                                        : LpColors.accentBright,
                                  ),
                                  onPressed: controller.cycleRepeat,
                                ),
                              ],
                            ),
                            const SizedBox(height: 8),
                            Align(
                              alignment: Alignment.centerRight,
                              child: IconButton(
                                tooltip: 'Coda',
                                icon: const Icon(Icons.queue_music_outlined),
                                onPressed: () => Navigator.of(context).push(
                                  MaterialPageRoute<void>(builder: (_) => const QueueScreen()),
                                ),
                              ),
                            ),
                            const SizedBox(height: 8),
                          ],
                        ),
                      );
                    },
                  ),
                ),
        ),
      ),
    );
  }
}

/// The turntable, following the song position (needle moves inwards).
/// Its own widget, so only it rebuilds on every position tick.
class _PlayerTurntable extends ConsumerWidget {
  const _PlayerTurntable({required this.song, required this.size, required this.playing});
  final Song song;
  final double size;
  final bool playing;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final position = ref.watch(positionProvider).value ?? Duration.zero;
    final duration = ref.watch(durationProvider).value ?? Duration.zero;
    final progress = duration.inMilliseconds <= 0
        ? 0.0
        : position.inMilliseconds / duration.inMilliseconds;
    return Turntable(
      song: song,
      size: size,
      playing: playing,
      progress: progress,
      heroTag: 'lp-cover',
    );
  }
}

class _PlayButton extends StatelessWidget {
  const _PlayButton({required this.playing, required this.onPressed});
  final bool playing;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: LpColors.accent,
      shape: const CircleBorder(),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onPressed,
        child: SizedBox.square(
          dimension: 72,
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 180),
            transitionBuilder: (child, animation) =>
                ScaleTransition(scale: animation, child: child),
            child: Icon(
              playing ? Icons.pause_outlined : Icons.play_arrow_outlined,
              key: ValueKey(playing),
              size: 40,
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
class _SeekBar extends ConsumerStatefulWidget {
  const _SeekBar();

  @override
  ConsumerState<_SeekBar> createState() => _SeekBarState();
}

class _SeekBarState extends ConsumerState<_SeekBar> {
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
      fontFamily: LpFonts.display,
      fontSize: 12,
      color: LpColors.textSecondary,
      fontFeatures: [FontFeature.tabularFigures()],
    );

    return Column(
      children: [
        SliderTheme(
          data: SliderTheme.of(context)
              .copyWith(overlayShape: const RoundSliderOverlayShape(overlayRadius: 14)),
          child: Slider(
            min: 0,
            max: maxMs > 0 ? maxMs : 1,
            value: maxMs > 0 ? valueMs : 0,
            onChanged: maxMs > 0 ? (v) => setState(() => _dragValueMs = v) : null,
            onChangeEnd: (v) async {
              await ref
                  .read(playerControllerProvider.notifier)
                  .seek(Duration(milliseconds: v.round()));
              if (mounted) setState(() => _dragValueMs = null);
            },
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(formatDuration(Duration(milliseconds: valueMs.round())), style: timeStyle),
              Text(formatDuration(duration), style: timeStyle),
            ],
          ),
        ),
      ],
    );
  }
}
