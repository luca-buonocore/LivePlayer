import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:liveplayer/features/queue/queue_state.dart';

List<String> items(QueueState<String> q) => [for (final e in q.entries) e.item];
String? cur(QueueState<String> q) => q.current?.item;

void main() {
  const empty = QueueState<String>();
  final abcd = empty.replace(['a', 'b', 'c', 'd']);

  group('building', () {
    test('replace starts at the given index', () {
      final q = empty.replace(['a', 'b', 'c'], startIndex: 1);
      expect(items(q), ['a', 'b', 'c']);
      expect(cur(q), 'b');
    });

    test('empty queue has no current and no next', () {
      expect(empty.current, isNull);
      expect(empty.next(), isNull);
      expect(empty.previous(), isNull);
      expect(empty.onTrackCompleted(), isNull);
    });

    test('playNext inserts right after current', () {
      final q = abcd.jumpTo(1).playNext('x');
      expect(items(q), ['a', 'b', 'x', 'c', 'd']);
      expect(cur(q), 'b');
    });

    test('add puts the song right after the current one, ahead of the album', () {
      expect(items(abcd.jumpTo(1).add('x')), ['a', 'b', 'x', 'c', 'd']);
    });

    test('songs added one after another play in the order they were added', () {
      final q = abcd.jumpTo(1).add('x').add('y').add('z');
      expect(items(q), ['a', 'b', 'x', 'y', 'z', 'c', 'd']);
      // Once they have played, the album goes on.
      var next = q;
      for (var i = 0; i < 3; i++) {
        next = next.next()!;
      }
      expect(cur(next), 'z');
      expect(cur(next.next()!), 'c');
    });

    test('a song added while queued songs play goes after the ones still waiting', () {
      final q = abcd.add('x').add('y').next()!.add('z');
      expect(cur(q), 'x');
      expect(items(q), ['a', 'x', 'y', 'z', 'b', 'c', 'd']);
    });

    test('play next goes before the songs already queued', () {
      expect(items(abcd.add('x').playNext('p').add('y')), ['a', 'p', 'x', 'y', 'b', 'c', 'd']);
    });

    test('queued songs stay first when shuffle is turned on', () {
      final q = abcd.add('x').add('y').withShuffle(true, random: Random(1));
      expect(items(q).take(3), ['a', 'x', 'y']);
      expect(items(q).toSet(), {'a', 'b', 'c', 'd', 'x', 'y'});
    });

    test('adding to an empty queue makes it current', () {
      expect(cur(empty.add('x')), 'x');
      expect(cur(empty.playNext('y')), 'y');
    });

    test('the same item can be queued twice with distinct entry ids', () {
      final q = abcd.add('a');
      expect(q.entries[0].item, q.entries[1].item);
      expect(q.entries[0].id, isNot(q.entries[1].id));
    });
  });

  group('next / previous / repeat', () {
    test('next walks forward and stops at the end with repeat off', () {
      var q = abcd;
      for (final expected in ['b', 'c', 'd']) {
        q = q.next()!;
        expect(cur(q), expected);
      }
      expect(q.next(), isNull);
      expect(q.onTrackCompleted(), isNull);
    });

    test('repeat all wraps around', () {
      final q = abcd.withRepeat(QueueRepeat.all).jumpTo(3);
      expect(cur(q.next()!), 'a');
      expect(cur(q.onTrackCompleted()!), 'a');
      expect(cur(q.jumpTo(0).previous()!), 'd');
    });

    test('repeat one replays on completion but manual next still skips', () {
      final q = abcd.withRepeat(QueueRepeat.one).jumpTo(1);
      expect(cur(q.onTrackCompleted()!), 'b');
      expect(cur(q.next()!), 'c');
      expect(cur(q.jumpTo(3).next()!), 'a'); // wraps like repeat all
    });

    test('previous at the first item stays there when repeat is off', () {
      expect(abcd.previous()!.currentIndex, 0);
      expect(cur(abcd.jumpTo(2).previous()!), 'b');
    });

    test('repeat mode cycles off → all → one → off', () {
      expect(QueueRepeat.off.next, QueueRepeat.all);
      expect(QueueRepeat.all.next, QueueRepeat.one);
      expect(QueueRepeat.one.next, QueueRepeat.off);
    });

    test('hasNext reflects repeat', () {
      final last = abcd.jumpTo(3);
      expect(last.hasNext, isFalse);
      expect(last.withRepeat(QueueRepeat.all).hasNext, isTrue);
    });
  });

  group('shuffle', () {
    test('enabling keeps current first and all items present', () {
      final q = abcd.jumpTo(2).withShuffle(true, random: Random(1));
      expect(q.shuffle, isTrue);
      expect(cur(q), 'c');
      expect(q.currentIndex, 0);
      expect(items(q).toSet(), {'a', 'b', 'c', 'd'});
    });

    test('disabling restores the original order and keeps current', () {
      final shuffled = abcd.jumpTo(2).withShuffle(true, random: Random(7));
      final moved = shuffled.next()!; // whatever comes next in shuffle
      final restored = moved.withShuffle(false);
      expect(items(restored), ['a', 'b', 'c', 'd']);
      expect(cur(restored), cur(moved));
    });

    test('replace while shuffle is on starts with the chosen item', () {
      final q = const QueueState<String>(shuffle: true)
          .replace(['a', 'b', 'c', 'd', 'e'], startIndex: 3, random: Random(3));
      expect(cur(q), 'd');
      expect(q.currentIndex, 0);
    });

    test('items added during shuffle survive un-shuffling in the right place', () {
      final q = abcd
          .jumpTo(1)
          .withShuffle(true, random: Random(5))
          .playNext('x')
          .add('z')
          .withShuffle(false);
      expect(items(q), ['a', 'b', 'x', 'z', 'c', 'd']);
      expect(cur(q), 'b');
    });

    test('shuffle is deterministic with a seeded Random', () {
      final a = abcd.withShuffle(true, random: Random(42));
      final b = abcd.withShuffle(true, random: Random(42));
      expect(items(a), items(b));
    });
  });

  group('editing', () {
    test('removing before current shifts the index', () {
      final q = abcd.jumpTo(2).removeAt(0);
      expect(items(q), ['b', 'c', 'd']);
      expect(cur(q), 'c');
    });

    test('removing the current item makes the next one current', () {
      final q = abcd.jumpTo(1).removeAt(1);
      expect(cur(q), 'c');
    });

    test('removing the last current item falls back to the previous one', () {
      final q = abcd.jumpTo(3).removeAt(3);
      expect(cur(q), 'c');
    });

    test('removing everything empties the queue', () {
      var q = empty.replace(['a']);
      q = q.removeAt(0);
      expect(q.isEmpty, isTrue);
      expect(q.currentIndex, -1);
    });

    test('removeWhere drops all matching entries', () {
      final q = empty.replace(['a', 'b', 'a', 'c'], startIndex: 3).removeWhere((s) => s == 'a');
      expect(items(q), ['b', 'c']);
      expect(cur(q), 'c');
    });

    test('move keeps the current entry current', () {
      final q = abcd.jumpTo(1).move(1, 3);
      expect(items(q), ['a', 'c', 'd', 'b']);
      expect(cur(q), 'b');
      expect(q.currentIndex, 3);

      final q2 = abcd.jumpTo(2).move(0, 3);
      expect(items(q2), ['b', 'c', 'd', 'a']);
      expect(cur(q2), 'c');
    });

    test('original order tracks play order when not shuffled', () {
      final q = abcd.move(0, 2).add('e').removeAt(1);
      expect([for (final e in q.entriesInOriginalOrder) e.item], items(q));
    });
  });

  group('end of an album or playlist', () {
    test('it starts again from the first song', () {
      final atEnd = abcd.jumpTo(3);
      expect(atEnd.onTrackCompleted(), isNull);
      final again = atEnd.restarted();
      expect(cur(again), 'a');
      expect(items(again), ['a', 'b', 'c', 'd']);
      expect(again.shuffle, isFalse);
    });

    test('shuffled by the user: a new random order, not with the song just played', () {
      for (var seed = 0; seed < 20; seed++) {
        final shuffled = abcd.withShuffle(true, random: Random(seed));
        final again = shuffled.jumpTo(3).restarted(random: Random(seed + 100));
        expect(again.shuffle, isTrue);
        expect(again.currentIndex, 0);
        expect(cur(again), isNot(cur(shuffled.jumpTo(3))));
        expect(items(again).toSet(), {'a', 'b', 'c', 'd'});
      }
    });
  });
}
