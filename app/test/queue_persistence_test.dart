import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:liveplayer/features/queue/queue_persistence.dart';
import 'package:liveplayer/features/queue/queue_state.dart';

void main() {
  // Items are plain strings; their id is their position in this list.
  const songs = ['A', 'B', 'C', 'D'];
  int idOf(String s) => songs.indexOf(s);
  Map<int, String> library([Set<String> missing = const {}]) => {
    for (final s in songs)
      if (!missing.contains(s)) idOf(s): s,
  };

  QueueSnapshot roundTrip(QueueSnapshot s) =>
      QueueSnapshot.fromJson(jsonDecode(jsonEncode(s.toJson())))!;

  test('queue, current song, position and modes survive a restart', () {
    final queue = const QueueState<String>()
        .replace(songs, startIndex: 2)
        .withRepeat(QueueRepeat.all);
    final saved = roundTrip(QueueSnapshot.of(queue, idOf, position: const Duration(seconds: 42)));
    final (restored, position) = saved.restore(library())!;
    expect([for (final e in restored.entries) e.item], songs);
    expect(restored.current!.item, 'C');
    expect(restored.repeat, QueueRepeat.all);
    expect(position, const Duration(seconds: 42));
    expect(restored.nextId, queue.nextId);
  });

  test('songs queued by the user are still told apart after a restart', () {
    final queue = const QueueState<String>().replace(songs).add(songs.last);
    final (restored, _) = roundTrip(QueueSnapshot.of(queue, idOf)).restore(library())!;
    final next = restored.add(songs[1]);
    // The new one goes after the one queued before the restart.
    expect([for (final e in next.entries.take(3)) e.item], [songs[0], songs.last, songs[1]]);
  });

  test('shuffled queue keeps play order and original order', () {
    final queue = const QueueState<String>().withShuffle(true).replace(songs, startIndex: 1);
    final (restored, _) = roundTrip(QueueSnapshot.of(queue, idOf)).restore(library())!;
    expect(restored.shuffle, isTrue);
    expect([for (final e in restored.entries) e.item], [for (final e in queue.entries) e.item]);
    expect(restored.originalOrder, queue.originalOrder);
    expect(restored.current!.item, 'B');
    // Turning shuffle off goes back to the album order.
    expect([for (final e in restored.withShuffle(false).entries) e.item], songs);
  });

  test('deleted songs are dropped; a deleted current song moves on from 0:00', () {
    final queue = const QueueState<String>().replace(songs, startIndex: 1);
    final snapshot = QueueSnapshot.of(queue, idOf, position: const Duration(seconds: 30));

    final (q1, p1) = snapshot.restore(library({'A'}))!;
    expect([for (final e in q1.entries) e.item], ['B', 'C', 'D']);
    expect(q1.current!.item, 'B');
    expect(p1, const Duration(seconds: 30));

    final (q2, p2) = snapshot.restore(library({'B'}))!;
    expect(q2.current!.item, 'C');
    expect(p2, Duration.zero);

    final last = QueueSnapshot.of(queue.jumpTo(3), idOf).restore(library({'D'}))!;
    expect(last.$1.current!.item, 'C');

    expect(snapshot.restore(<int, String>{}), isNull);
  });

  test('unknown or broken data is ignored', () {
    expect(QueueSnapshot.fromJson(null), isNull);
    expect(QueueSnapshot.fromJson({'version': 99}), isNull);
    expect(QueueSnapshot.fromJson({'version': 1, 'entries': 'x'}), isNull);
  });

  test('store saves, loads and clears the file', () async {
    final dir = await Directory.systemTemp.createTemp('lp_queue');
    addTearDown(() => dir.delete(recursive: true));
    final store = QueueStore(File('${dir.path}/queue.json'));
    expect(await store.load(), isNull);

    final queue = const QueueState<String>().replace(songs, startIndex: 3);
    await store.save(QueueSnapshot.of(queue, idOf, position: const Duration(seconds: 5)));
    final loaded = await store.load();
    expect(loaded!.currentIndex, 3);
    expect(loaded.position, const Duration(seconds: 5));

    await store.save(null);
    expect(await store.load(), isNull);
    expect(store.file.existsSync(), isFalse);
  });
}
