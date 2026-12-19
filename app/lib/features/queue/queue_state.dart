import 'dart:math';

import 'package:flutter/foundation.dart';

import '../../core/list_utils.dart';

enum QueueRepeat {
  off,
  all,
  one;

  QueueRepeat get next => QueueRepeat.values[(index + 1) % QueueRepeat.values.length];
}

/// One slot in the queue. [id] is unique within a queue, so the same item can
/// be queued more than once.
@immutable
class QueueEntry<T> {
  const QueueEntry(this.id, this.item);
  final int id;
  final T item;

  @override
  String toString() => 'QueueEntry($id, $item)';
}

/// Immutable, side-effect free play queue.
///
/// [entries] is the *play order*. [originalOrder] holds the entry ids in the
/// unshuffled order: when shuffle is off it always matches [entries].
/// [queued] are the entries the user put in the queue one by one: they play
/// after the current song and before the rest of the album or playlist.
@immutable
class QueueState<T> {
  const QueueState({
    this.entries = const [],
    this.originalOrder = const [],
    this.currentIndex = -1,
    this.shuffle = false,
    this.repeat = QueueRepeat.off,
    this.nextId = 0,
    this.queued = const {},
  });

  final List<QueueEntry<T>> entries;
  final List<int> originalOrder;

  /// Index into [entries]; -1 when the queue is empty.
  final int currentIndex;
  final bool shuffle;
  final QueueRepeat repeat;

  /// Next free entry id.
  final int nextId;

  /// Ids of the entries added with "play next" or "add to queue".
  final Set<int> queued;

  bool get isEmpty => entries.isEmpty;
  int get length => entries.length;

  QueueEntry<T>? get current =>
      currentIndex >= 0 && currentIndex < entries.length ? entries[currentIndex] : null;

  /// Entries in unshuffled order.
  List<QueueEntry<T>> get entriesInOriginalOrder {
    final byId = {for (final e in entries) e.id: e};
    return [for (final id in originalOrder) byId[id]!];
  }

  bool get hasNext =>
      entries.isNotEmpty && (currentIndex < entries.length - 1 || repeat != QueueRepeat.off);

  QueueState<T> _copy({
    List<QueueEntry<T>>? entries,
    List<int>? originalOrder,
    int? currentIndex,
    bool? shuffle,
    QueueRepeat? repeat,
    int? nextId,
    Set<int>? queued,
  }) {
    final newEntries = entries ?? this.entries;
    final newShuffle = shuffle ?? this.shuffle;
    return QueueState<T>(
      entries: List.unmodifiable(newEntries),
      // Keep the invariant: unshuffled => original order == play order.
      originalOrder: List.unmodifiable(
        newShuffle ? (originalOrder ?? this.originalOrder) : [for (final e in newEntries) e.id],
      ),
      currentIndex: newEntries.isEmpty ? -1 : (currentIndex ?? this.currentIndex),
      shuffle: newShuffle,
      repeat: repeat ?? this.repeat,
      nextId: nextId ?? this.nextId,
      queued: Set.unmodifiable(queued ?? this.queued),
    );
  }

  // -- building the queue -------------------------------------------------------

  /// Replaces the queue with [items], starting at [startIndex]. If shuffle is
  /// on, the start item plays first and the rest is shuffled.
  QueueState<T> replace(List<T> items, {int startIndex = 0, Random? random}) {
    if (items.isEmpty) return QueueState<T>(shuffle: shuffle, repeat: repeat, nextId: nextId);
    RangeError.checkValidIndex(startIndex, items, 'startIndex');
    final newEntries = [for (var i = 0; i < items.length; i++) QueueEntry(nextId + i, items[i])];
    final base = QueueState<T>(
      entries: newEntries,
      originalOrder: [for (final e in newEntries) e.id],
      currentIndex: startIndex,
      repeat: repeat,
      nextId: nextId + items.length,
    );
    return shuffle ? base.withShuffle(true, random: random) : base;
  }

  /// Inserts [item] right after the current entry ("play next").
  QueueState<T> playNext(T item) => _insertQueued(item, afterQueued: false);

  /// Puts [item] in the queue: after the current entry and the songs queued
  /// before it, ahead of the rest of the album or playlist.
  QueueState<T> add(T item) => _insertQueued(item, afterQueued: true);

  QueueState<T> _insertQueued(T item, {required bool afterQueued}) {
    final entry = QueueEntry(nextId, item);
    if (entries.isEmpty) return _single(entry);
    int after(List<int> ids, int from) {
      var i = from;
      while (afterQueued && i < ids.length && queued.contains(ids[i])) {
        i++;
      }
      return i;
    }

    final playOrder = List.of(entries)
      ..insert(after([for (final e in entries) e.id], currentIndex + 1), entry);
    final original = List.of(originalOrder);
    original.insert(after(original, original.indexOf(current!.id) + 1), entry.id);
    return _copy(
      entries: playOrder,
      originalOrder: original,
      nextId: nextId + 1,
      queued: {...queued, entry.id},
    );
  }

  QueueState<T> _single(QueueEntry<T> entry) =>
      _copy(entries: [entry], originalOrder: [entry.id], currentIndex: 0, nextId: nextId + 1);

  // -- editing ------------------------------------------------------------------

  /// Removes the entry at [index] (play order). If it was the current one, the
  /// following entry becomes current (or the previous one at the end).
  QueueState<T> removeAt(int index) {
    RangeError.checkValidIndex(index, entries, 'index');
    final removed = entries[index];
    final playOrder = List.of(entries)..removeAt(index);
    var newIndex = currentIndex;
    if (index < currentIndex) {
      newIndex--;
    } else if (index == currentIndex && newIndex >= playOrder.length) {
      newIndex = playOrder.length - 1;
    }
    return _copy(
      entries: playOrder,
      originalOrder: [
        for (final id in originalOrder)
          if (id != removed.id) id,
      ],
      currentIndex: newIndex,
    );
  }

  /// Removes every entry whose item matches [test] (e.g. a deleted song).
  QueueState<T> removeWhere(bool Function(T item) test) {
    var state = this;
    for (var i = state.entries.length - 1; i >= 0; i--) {
      if (test(state.entries[i].item)) state = state.removeAt(i);
    }
    return state;
  }

  /// Moves the entry at [from] so it ends up at [to] (play order). The current
  /// entry stays current.
  QueueState<T> move(int from, int to) {
    if (from == to) return this;
    final currentId = current?.id;
    final playOrder = moveItem(entries, from, to);
    return _copy(entries: playOrder, currentIndex: playOrder.indexWhere((e) => e.id == currentId));
  }

  QueueState<T> jumpTo(int index) {
    RangeError.checkValidIndex(index, entries, 'index');
    return _copy(currentIndex: index);
  }

  // -- navigation ---------------------------------------------------------------

  /// Manual "next". Returns null when there is nothing after the last entry
  /// and repeat is off. Repeat-one does not trap a manual skip.
  QueueState<T>? next() {
    if (entries.isEmpty) return null;
    if (currentIndex < entries.length - 1) return _copy(currentIndex: currentIndex + 1);
    if (repeat == QueueRepeat.off) return null;
    return _copy(currentIndex: 0);
  }

  /// Manual "previous". At the first entry it wraps when repeat is on,
  /// otherwise stays on the first entry (the player restarts it).
  QueueState<T>? previous() {
    if (entries.isEmpty) return null;
    if (currentIndex > 0) return _copy(currentIndex: currentIndex - 1);
    if (repeat == QueueRepeat.off) return this;
    return _copy(currentIndex: entries.length - 1);
  }

  /// Called when the current track finished on its own. Returns null when the
  /// queue is over.
  QueueState<T>? onTrackCompleted() {
    if (entries.isEmpty) return null;
    if (repeat == QueueRepeat.one) return this;
    return next();
  }

  /// The queue again from its first song, when it is over. If shuffle is on
  /// (the user turned it on), in a new random order, avoiding the song that
  /// just played as the first one.
  QueueState<T> restarted({Random? random}) {
    if (entries.isEmpty) return this;
    if (!shuffle) return _copy(currentIndex: 0);
    final last = current;
    final order = [...entries]..shuffle(random);
    if (order.length > 1 && order.first.id == last?.id) {
      order.add(order.removeAt(0));
    }
    return _copy(entries: List.unmodifiable(order), currentIndex: 0);
  }

  // -- modes --------------------------------------------------------------------

  QueueState<T> withRepeat(QueueRepeat mode) => _copy(repeat: mode);

  /// Turning shuffle on keeps the current entry and puts it first, then the
  /// songs the user queued, in their order, and everything else shuffled. Turning it off restores the original order and
  /// keeps the current entry.
  QueueState<T> withShuffle(bool enabled, {Random? random}) {
    if (enabled == shuffle) return this;
    final currentEntry = current;
    if (enabled) {
      final waiting = [
        for (final e in entries.skip(currentIndex + 1))
          if (queued.contains(e.id)) e,
      ];
      final rest = [
        for (final e in entries)
          if (e.id != currentEntry?.id && !waiting.contains(e)) e,
      ]..shuffle(random);
      final playOrder = [?currentEntry, ...waiting, ...rest];
      return QueueState<T>(
        entries: List.unmodifiable(playOrder),
        originalOrder: List.unmodifiable(originalOrder),
        currentIndex: playOrder.isEmpty ? -1 : 0,
        shuffle: true,
        repeat: repeat,
        nextId: nextId,
        queued: queued,
      );
    }
    final playOrder = entriesInOriginalOrder;
    return _copy(
      entries: playOrder,
      shuffle: false,
      currentIndex: playOrder.indexWhere((e) => e.id == currentEntry?.id),
    );
  }
}
