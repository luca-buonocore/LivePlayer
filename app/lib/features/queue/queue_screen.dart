import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/layout.dart';
import '../../core/format.dart';
import '../../core/strings.dart';
import '../../core/theme.dart';
import '../../widgets/vinyl_disc.dart';
import '../../widgets/empty_state.dart';
import '../../widgets/playing_bars.dart';
import '../player/player_controller.dart';

/// The play queue: tap to jump, drag to reorder, swipe (or, on a computer,
/// the x button) to remove.
class QueueScreen extends ConsumerWidget {
  const QueueScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final queue = ref.watch(playerControllerProvider);
    final controller = ref.read(playerControllerProvider.notifier);
    final wide = isWideLayout(context);
    final playing = ref.watch(playerStateProvider).value?.playing ?? false;

    return Scaffold(
      appBar: AppBar(title: const Text('Coda')),
      body: ReadableWidth(
        child: queue.isEmpty
            ? const EmptyState(icon: Icons.queue_music_outlined, title: LpStrings.emptyQueue)
            : ReorderableListView.builder(
                buildDefaultDragHandles: false,
                itemCount: queue.length,
                onReorderItem: (oldIndex, newIndex) => controller.move(oldIndex, newIndex),
                itemBuilder: (context, i) {
                  final entry = queue.entries[i];
                  final song = entry.item;
                  final isCurrent = i == queue.currentIndex;
                  final isPast = i < queue.currentIndex;
                  return Dismissible(
                    key: ValueKey(entry.id),
                    direction: DismissDirection.endToStart,
                    background: Container(
                      alignment: Alignment.centerRight,
                      padding: const EdgeInsets.only(right: 24),
                      color: LpColors.accent,
                      child: const Icon(Icons.delete_outline_outlined),
                    ),
                    onDismissed: (_) => controller.removeAt(i),
                    child: Opacity(
                      opacity: isPast ? 0.45 : 1,
                      child: ListTile(
                        onTap: () => controller.jumpTo(i),
                        leading: VinylDisc(song: song, size: 44, spinning: false),
                        visualDensity: const VisualDensity(vertical: -4),
                        minVerticalPadding: 4,
                        title: Text(
                          song.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontWeight: FontWeight.w600,
                            color: isCurrent ? LpColors.accentBright : LpColors.textPrimary,
                          ),
                        ),
                        subtitle: Text(
                          '${song.artist} · ${formatDurationMs(song.durationMs)}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (isCurrent)
                              Padding(
                                padding: const EdgeInsets.only(right: 8),
                                child: PlayingBars(playing: playing, size: 18),
                              ),
                            // A mouse cannot swipe: on a computer, a button.
                            if (wide && !isCurrent)
                              IconButton(
                                tooltip: 'Rimuovi dalla coda',
                                icon: const Icon(Icons.close, size: 20),
                                color: LpColors.textSecondary,
                                onPressed: () => controller.removeAt(i),
                              ),
                            ReorderableDragStartListener(
                              index: i,
                              child: const Padding(
                                padding: EdgeInsets.all(8),
                                child: Icon(Icons.drag_handle_outlined),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                },
              ),
      ),
    );
  }
}
