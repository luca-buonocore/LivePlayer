import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/layout.dart';
import '../../core/theme.dart';
import '../../providers.dart';
import '../../widgets/empty_state.dart';
import '../../widgets/lp_icons.dart';
import '../../widgets/song_actions.dart';
import '../../widgets/song_tile.dart';
import '../player/player_controller.dart';

const likedSongsTitle = 'Brani che ti piacciono';

/// The cover of the liked songs: the full heart with the red label.
class LikedSongsCover extends StatelessWidget {
  const LikedSongsCover({super.key, required this.size});

  final double size;

  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(LpRadius.image),
    child: Container(
      width: size,
      height: size,
      color: LpColors.surfaceHigh,
      alignment: Alignment.center,
      child: LpIcon(LpGlyph.liked, size: size * 0.55, color: LpColors.textPrimary),
    ),
  );
}

/// All the songs with a like, the latest first. Built from the likes, so it
/// cannot be edited like a playlist: a song leaves it when its like is removed.
class LikedSongsScreen extends ConsumerWidget {
  const LikedSongsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final songs = ref.watch(likedSongsProvider);
    final player = ref.read(playerControllerProvider.notifier);
    return Scaffold(
      appBar: AppBar(title: const Text(likedSongsTitle)),
      body: ReadableWidth(
        child: songs.isEmpty
            ? const EmptyState(
                iconWidget: LpIcon(LpGlyph.like, size: 72, color: LpColors.textSecondary),
                title: 'Ancora nessun brano',
                body: 'Metti mi piace a un brano dal player o dal suo menu: lo trovi qui.',
              )
            : ListView.builder(
                padding: const EdgeInsets.only(bottom: 16),
                itemCount: songs.length + 1,
                itemBuilder: (context, i) {
                  if (i == 0) {
                    return Padding(
                      padding: const EdgeInsets.fromLTRB(16, 4, 8, 8),
                      child: Row(
                        children: [
                          Text(
                            songs.length == 1 ? '1 brano' : '${songs.length} brani',
                            style: const TextStyle(color: LpColors.textSecondary),
                          ),
                          const Spacer(),
                          IconButton(
                            tooltip: 'Casuale',
                            icon: const LpIcon(LpGlyph.shuffle),
                            onPressed: () => player.playSongs(
                              songs,
                              startIndex: DateTime.now().microsecond % songs.length,
                              shuffle: true,
                            ),
                          ),
                          IconButton(
                            tooltip: 'Riproduci',
                            iconSize: 48,
                            icon: const LpIcon(LpGlyph.play),
                            onPressed: () => player.playSongs(songs, shuffle: false),
                          ),
                        ],
                      ),
                    );
                  }
                  final song = songs[i - 1];
                  return SongTile(
                    song: song,
                    onTap: () => player.playSongs(songs, startIndex: i - 1),
                    onMore: () => showSongActions(context, ref, song),
                  );
                },
              ),
      ),
    );
  }
}
