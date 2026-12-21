import '../../data/db/database.dart';
import '../queue/queue_state.dart';
import '../search/search_logic.dart' show normalizeForSearch;

/// "1 brano", "512 brani".
String songCountLabel(int n) => n == 1 ? '1 brano' : '$n brani';

/// How long [songs] last: "31 h 54 min", "43 min"; null when nothing is known.
String? totalLength(Iterable<Song> songs) {
  final ms = songs.fold<int>(0, (sum, s) => sum + (s.durationMs ?? 0));
  if (ms == 0) return null;
  final minutes = (ms / 60000).round();
  if (minutes < 1) return '1 min';
  final hours = minutes ~/ 60;
  return hours == 0 ? '$minutes min' : '$hours h ${minutes % 60} min';
}

/// The indexes of the [songs] with every word of [query] in the title, the
/// artist or the album; all of them for an empty query.
List<int> searchSongs(List<Song> songs, String query) {
  final words = normalizeForSearch(query).split(' ').where((w) => w.isNotEmpty).toList();
  final found = <int>[];
  for (final (i, s) in songs.indexed) {
    if (words.isNotEmpty) {
      final text = normalizeForSearch('${s.title} ${s.artist} ${s.album ?? ''}');
      if (!words.every(text.contains)) continue;
    }
    found.add(i);
  }
  return found;
}

/// Where in the playlist [songs] the player is; null when it is playing
/// something else. The queue is this playlist when it holds nearly all of
/// its songs: a few may have been added to it, or left the queue, since.
int? playingIndex(QueueState<Song> queue, List<Song> songs) {
  final current = queue.current?.item.id;
  if (current == null || songs.isEmpty) return null;
  final at = songs.indexWhere((s) => s.id == current);
  if (at < 0) return null;
  final queued = {for (final e in queue.entries) e.item.id};
  final here = songs.where((s) => queued.contains(s.id)).length;
  return here >= songs.length * 0.8 ? at : null;
}
