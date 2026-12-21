import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../providers.dart';
import 'playlist_turntable.dart';
import 'playlists_screen.dart';

/// One playlist on its own page (from Home): on the turntable, songs open.
class PlaylistDetailScreen extends ConsumerWidget {
  const PlaylistDetailScreen({super.key, required this.playlistId});
  final int playlistId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Deleted (from its menu, or on another device): nothing left to show.
    ref.listen(playlistProvider(playlistId), (previous, next) {
      if (previous?.value != null && next.hasValue && next.value == null) {
        Navigator.of(context).maybePop();
      }
    });
    final playlist = ref.watch(playlistProvider(playlistId)).value;
    return Scaffold(
      appBar: AppBar(title: const Text('Playlist')),
      body: playlist == null
          ? const SizedBox.shrink()
          : PlaylistTurntable(
              record: PlaylistRecord(playlist),
              startOpen: true,
              menu: PlaylistMenu(playlist: playlist),
            ),
    );
  }
}
