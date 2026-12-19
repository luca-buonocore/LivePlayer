import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'queue_state.dart';

/// The play queue as stored on disk: item ids instead of items.
@immutable
class QueueSnapshot {
  const QueueSnapshot({
    required this.entries,
    required this.originalOrder,
    required this.currentIndex,
    required this.shuffle,
    required this.repeat,
    required this.nextId,
    required this.position,
    this.queued = const [],
  });

  /// (entry id, item id) in play order.
  final List<(int, int)> entries;
  final List<int> originalOrder;
  final int currentIndex;
  final bool shuffle;
  final QueueRepeat repeat;
  final int nextId;

  /// Position in the current track.
  final Duration position;

  /// Entry ids the user queued one by one.
  final List<int> queued;

  static QueueSnapshot of<T>(
    QueueState<T> state,
    int Function(T item) idOf, {
    Duration position = Duration.zero,
  }) => QueueSnapshot(
    entries: [for (final e in state.entries) (e.id, idOf(e.item))],
    originalOrder: state.originalOrder,
    currentIndex: state.currentIndex,
    shuffle: state.shuffle,
    repeat: state.repeat,
    nextId: state.nextId,
    position: position,
    queued: [...state.queued],
  );

  Map<String, Object?> toJson() => {
    'version': 1,
    'entries': [
      for (final (entry, item) in entries) [entry, item],
    ],
    'originalOrder': originalOrder,
    'currentIndex': currentIndex,
    'shuffle': shuffle,
    'repeat': repeat.name,
    'nextId': nextId,
    'positionMs': position.inMilliseconds,
    'queued': queued,
  };

  /// Null when [json] is not a snapshot this version understands.
  static QueueSnapshot? fromJson(Object? json) {
    try {
      final map = json! as Map<String, Object?>;
      if (map['version'] != 1) return null;
      return QueueSnapshot(
        entries: [
          for (final e in (map['entries']! as List<Object?>).cast<List<Object?>>())
            (e[0]! as int, e[1]! as int),
        ],
        originalOrder: [for (final id in map['originalOrder']! as List<Object?>) id! as int],
        currentIndex: map['currentIndex']! as int,
        shuffle: map['shuffle']! as bool,
        repeat: QueueRepeat.values.firstWhere(
          (r) => r.name == map['repeat'],
          orElse: () => QueueRepeat.off,
        ),
        nextId: map['nextId']! as int,
        position: Duration(milliseconds: map['positionMs']! as int),
        // Missing in files saved before queued songs were told apart.
        queued: [for (final id in (map['queued'] as List<Object?>?) ?? const []) id! as int],
      );
    } catch (_) {
      return null;
    }
  }

  /// Rebuilds the queue with the items that still exist ([items] by id).
  /// Entries of deleted items are dropped; if the current one was deleted,
  /// the next surviving entry becomes current from the start.
  /// Null when nothing is left.
  (QueueState<T>, Duration)? restore<T>(Map<int, T> items) {
    final kept = <QueueEntry<T>>[];
    var currentIndex = -1;
    var currentKept = false;
    for (var i = 0; i < entries.length; i++) {
      final (entryId, itemId) = entries[i];
      final item = items[itemId];
      if (i == this.currentIndex) {
        currentIndex = kept.length; // this entry, or the next surviving one
        currentKept = item != null;
      }
      if (item != null) kept.add(QueueEntry(entryId, item));
    }
    if (kept.isEmpty) return null;
    if (currentIndex < 0 || currentIndex >= kept.length) {
      currentIndex = currentIndex < 0 ? 0 : kept.length - 1;
      currentKept = false;
    }

    final keptIds = {for (final e in kept) e.id};
    var original = [
      for (final id in originalOrder)
        if (keptIds.contains(id)) id,
    ];
    if (!shuffle || original.length != kept.length) {
      original = [for (final e in kept) e.id];
    }
    final maxId = kept.map((e) => e.id).reduce((a, b) => a > b ? a : b);
    final state = QueueState<T>(
      entries: List.unmodifiable(kept),
      originalOrder: List.unmodifiable(original),
      currentIndex: currentIndex,
      shuffle: shuffle && original.length == kept.length,
      repeat: repeat,
      nextId: nextId > maxId ? nextId : maxId + 1,
      queued: Set.unmodifiable(queued.where(keptIds.contains)),
    );
    return (state, currentKept ? position : Duration.zero);
  }
}

/// Saves the queue as JSON in one file (written atomically).
class QueueStore {
  QueueStore(this.file);
  final File file;

  Future<QueueSnapshot?> load() async {
    try {
      if (!await file.exists()) return null;
      return QueueSnapshot.fromJson(jsonDecode(await file.readAsString()));
    } catch (e) {
      debugPrint('Queue not restored: $e');
      return null;
    }
  }

  /// [snapshot] null (empty queue) deletes the file.
  Future<void> save(QueueSnapshot? snapshot) async {
    try {
      if (snapshot == null || snapshot.entries.isEmpty) {
        if (await file.exists()) await file.delete();
        return;
      }
      final tmp = File('${file.path}.tmp');
      await tmp.writeAsString(jsonEncode(snapshot.toJson()), flush: true);
      await tmp.rename(file.path);
    } catch (e) {
      debugPrint('Queue not saved: $e');
    }
  }
}
