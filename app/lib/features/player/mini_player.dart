import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme.dart';
import '../../widgets/vinyl_disc.dart';
import 'player_controller.dart';
import 'player_screen.dart';
import '../../widgets/lp_icons.dart';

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
