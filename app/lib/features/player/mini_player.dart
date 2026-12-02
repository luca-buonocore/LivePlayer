import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme.dart';
import '../../widgets/vinyl_disc.dart';
import 'player_controller.dart';
import 'player_screen.dart';
import '../../widgets/lp_icons.dart';
import '../../widgets/like_button.dart';
import '../queue/queue_screen.dart';
import '../queue/queue_state.dart';

/// Compact player pinned above the tab bar.
class MiniPlayer extends ConsumerWidget {
  const MiniPlayer({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final song = ref.watch(playerControllerProvider.select((q) => q.current?.item));
    if (song == null) return const SizedBox.shrink();
    final playing = ref.watch(playerStateProvider).value?.playing ?? false;
    final controller = ref.read(playerControllerProvider.notifier);
    final hasNext = ref.watch(playerControllerProvider.select((q) => q.hasNext));

    return Material(
      color: LpColors.surface,
      child: GestureDetector(
        // Swipe sideways to change song, up to open the player.
        onHorizontalDragEnd: (d) {
          final v = d.primaryVelocity ?? 0;
          if (v.abs() < 400) return;
          HapticFeedback.selectionClick();
          v < 0 ? (hasNext ? controller.next() : null) : controller.previous();
        },
        onVerticalDragEnd: (d) {
          if ((d.primaryVelocity ?? 0) < -300) openPlayerScreen(context);
        },
        child: InkWell(
          onTap: () => openPlayerScreen(context),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const _MiniProgress(),
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 6, 4, 6),
                child: Row(
                  children: [
                    Hero(
                      tag: 'lp-cover',
                      child: VinylDisc(
                        song: song,
                        size: 46,
                        spinning: playing,
                        labelFraction: VinylDisc.fullPicture,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: AnimatedSwitcher(
                        duration: const Duration(milliseconds: 200),
                        layoutBuilder: (current, previous) => Stack(
                          alignment: Alignment.centerLeft,
                          children: [...previous, ?current],
                        ),
                        child: Column(
                          key: ValueKey(song.id),
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              song.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontWeight: FontWeight.w600),
                            ),
                            Text(
                              song.artist,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 13, color: LpColors.textSecondary),
                            ),
                          ],
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: playing ? 'Pausa' : 'Riproduci',
                      icon: AnimatedSwitcher(
                        duration: const Duration(milliseconds: 160),
                        transitionBuilder: (child, animation) =>
                            ScaleTransition(scale: animation, child: child),
                        child: LpIcon(
                          playing ? LpGlyph.pause : LpGlyph.play,
                          key: ValueKey(playing),
                          size: 34,
                        ),
                      ),
                      onPressed: () {
                        HapticFeedback.lightImpact();
                        controller.togglePlay();
                      },
                    ),
                    IconButton(
                      tooltip: 'Successivo',
                      icon: const Icon(Icons.skip_next_outlined, size: 28),
                      onPressed: hasNext
                          ? () {
                              HapticFeedback.selectionClick();
                              controller.next();
                            }
                          : null,
                    ),
                  ],
                ),
              ),
              const Divider(height: 1),
            ],
          ),
        ),
      ),
    );
  }
}

class _MiniProgress extends ConsumerWidget {
  const _MiniProgress();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final position = ref.watch(positionProvider).value ?? Duration.zero;
    final duration = ref.watch(durationProvider).value;
    final value = (duration == null || duration.inMilliseconds == 0)
        ? 0.0
        : (position.inMilliseconds / duration.inMilliseconds).clamp(0.0, 1.0);
    return LinearProgressIndicator(
      value: value,
      minHeight: 2,
      backgroundColor: LpColors.divider,
      valueColor: const AlwaysStoppedAnimation(LpColors.accentBright),
    );
  }
}

/// The player at the bottom of a computer window: the song on the left, the
/// controls and the position in the middle, the queue on the right (like a
/// desktop music app). The song opens the full player.
class DesktopPlayerBar extends ConsumerWidget {
  const DesktopPlayerBar({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final queue = ref.watch(playerControllerProvider);
    final song = queue.current?.item;
    if (song == null) return const SizedBox.shrink();
    final playing = ref.watch(playerStateProvider).value?.playing ?? false;
    final controller = ref.read(playerControllerProvider.notifier);
    final off = LpColors.textSecondary.withValues(alpha: 0.55);

    return Material(
      color: LpColors.surface,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Divider(height: 1),
          SizedBox(
            height: 88,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(
                children: [
                  // The song: opens the full player.
                  Expanded(
                    flex: 3,
                    child: Row(
                      children: [
                        Flexible(
                          child: InkWell(
                            borderRadius: BorderRadius.circular(8),
                            onTap: () => openPlayerScreen(context),
                            child: Padding(
                              padding: const EdgeInsets.all(4),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Hero(
                                    tag: 'lp-cover',
                                    child: VinylDisc(
                                      song: song,
                                      size: 56,
                                      spinning: playing,
                                      labelFraction: VinylDisc.fullPicture,
                                    ),
                                  ),
                                  const SizedBox(width: 12),
                                  Flexible(
                                    child: Column(
                                      mainAxisSize: MainAxisSize.min,
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          song.title,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(fontWeight: FontWeight.w600),
                                        ),
                                        Text(
                                          song.artist,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            fontSize: 13,
                                            color: LpColors.textSecondary,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                        LikeButton(songId: song.id, size: 24),
                      ],
                    ),
                  ),
                  // Controls and position.
                  Expanded(
                    flex: 4,
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            IconButton(
                              tooltip: 'Casuale',
                              icon: LpIcon(
                                LpGlyph.shuffle,
                                size: 20,
                                color: queue.shuffle ? LpColors.textPrimary : off,
                              ),
                              onPressed: controller.toggleShuffle,
                            ),
                            IconButton(
                              tooltip: 'Precedente',
                              icon: const Icon(Icons.skip_previous_outlined, size: 26),
                              onPressed: controller.previous,
                            ),
                            IconButton(
                              tooltip: playing ? 'Pausa' : 'Riproduci',
                              icon: LpIcon(playing ? LpGlyph.pause : LpGlyph.play, size: 40),
                              onPressed: controller.togglePlay,
                            ),
                            IconButton(
                              tooltip: 'Successivo',
                              icon: const Icon(Icons.skip_next_outlined, size: 26),
                              onPressed: queue.hasNext ? controller.next : null,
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
                                size: 20,
                                color: queue.repeat == QueueRepeat.off ? off : LpColors.textPrimary,
                              ),
                              onPressed: controller.cycleRepeat,
                            ),
                          ],
                        ),
                        const SizedBox(height: 22, child: SeekBar(inline: true)),
                      ],
                    ),
                  ),
                  // The queue.
                  Expanded(
                    flex: 3,
                    child: Align(
                      alignment: Alignment.centerRight,
                      child: IconButton(
                        tooltip: 'Coda',
                        icon: const LpIcon(LpGlyph.queue, size: 22),
                        onPressed: () =>
                            Navigator.of(context)
                                .push(MaterialPageRoute<void>(builder: (_) => const QueueScreen())),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
