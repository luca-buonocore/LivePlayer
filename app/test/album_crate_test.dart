import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liveplayer/data/db/database.dart';
import 'package:liveplayer/features/library/album_crate.dart';
import 'package:liveplayer/features/library/album_flip.dart';
import 'package:liveplayer/features/library/library_logic.dart';
import 'package:material_ui/material_ui.dart';

Song _song(int id, String album) => Song(
  id: id,
  title: 'Brano $id',
  artist: 'Artista',
  filePath: 'songs/$id.m4a',
  addedAt: DateTime(2026, 12, 1, 10, id),
  creditsResolved: false,
  album: album,
  albumId: album,
  trackNumber: 1,
);

void main() {
  List<AlbumGroup> albums(int n) =>
      groupAlbums([for (var i = 1; i <= n; i++) _song(i, 'Album $i')]);

  Widget app(List<AlbumGroup> list, {void Function(AlbumGroup)? onOpen}) => ProviderScope(
    child: MaterialApp(
      home: Scaffold(
        body: AlbumCrate(albums: list, onOpen: onOpen ?? (_) {}),
      ),
    ),
  );

  Future<void> pullDown(WidgetTester tester, {int records = 1}) async {
    for (var i = 0; i < records; i++) {
      await tester.drag(find.byType(AlbumCrate), const Offset(0, 160));
      await tester.pumpAndSettle();
    }
  }

  int front(WidgetTester tester, List<AlbumGroup> list) =>
      list.indexWhere((a) => find.text(a.name).evaluate().isNotEmpty);

  testWidgets('flipping keeps its place, also when the library changes', (tester) async {
    final list = albums(6);
    await tester.pumpWidget(app(list));
    expect(front(tester, list), 0);

    await pullDown(tester, records: 3);
    expect(front(tester, list), 3);

    // A download finishes: the library rebuilds with one more album.
    await tester.pumpWidget(app([...list, ...albums(7).skip(6)]));
    await tester.pumpAndSettle();
    expect(find.text(list[3].name), findsOneWidget);
    expect(find.text(list[0].name), findsNothing);
  });

  testWidgets('pulling the front record down brings the next, pushing up the previous', (
    tester,
  ) async {
    final list = albums(5);
    await tester.pumpWidget(app(list));

    await pullDown(tester);
    expect(front(tester, list), 1);
    // A gentle flick: one more.
    await tester.fling(find.byType(AlbumCrate), const Offset(0, 60), 400);
    await tester.pumpAndSettle();
    expect(front(tester, list), 2);

    // Up: back to the previous one, also from the title below.
    await tester.fling(find.text(list[2].name), const Offset(0, -60), 400);
    await tester.pumpAndSettle();
    expect(front(tester, list), 1);

    // Sideways does nothing.
    await tester.fling(find.byType(AlbumCrate), const Offset(-300, 0), 1500);
    await tester.pumpAndSettle();
    expect(front(tester, list), 1);
  });

  testWidgets('a strong flick glides over many records, like a web page', (tester) async {
    final list = albums(40);
    await tester.pumpWidget(app(list));

    await tester.fling(find.byType(AlbumCrate), const Offset(0, 200), 3000);
    await tester.pumpAndSettle();
    final after = front(tester, list);
    expect(after, greaterThan(3));

    // Flicking harder goes further.
    await tester.fling(find.byType(AlbumCrate), const Offset(0, 200), 8000);
    await tester.pumpAndSettle();
    expect(front(tester, list) - after, greaterThan(after));

    // And never past the last record.
    await tester.fling(find.byType(AlbumCrate), const Offset(0, 400), 30000);
    await tester.pumpAndSettle();
    expect(front(tester, list), list.length - 1);
  });

  testWidgets('a slow, slightly crooked finger on the cover scrolls too (iPhone)', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    final list = albums(4);
    await tester.pumpWidget(app(list));

    final finger = await tester.startGesture(tester.getCenter(find.byType(AlbumCrate)));
    for (var i = 0; i < 40; i++) {
      await finger.moveBy(Offset(i.isEven ? 2 : -1, 4)); // down, wobbling sideways
      await tester.pump(const Duration(milliseconds: 8));
    }
    await finger.up();
    await tester.pumpAndSettle();
    expect(front(tester, list), 1);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('tapping the front record opens it', (tester) async {
    final list = albums(3);
    AlbumGroup? opened;
    await tester.pumpWidget(app(list, onOpen: (a) => opened = a));
    await pullDown(tester);
    await tester.tap(find.byType(AlbumCrate));
    expect(opened?.name, list[1].name);
  });

  testWidgets('mouse wheel: notches add up', (tester) async {
    final list = albums(10);
    await tester.pumpWidget(app(list));
    final center = tester.getCenter(find.byType(AlbumCrate));
    final mouse = TestPointer(1, PointerDeviceKind.mouse)..hover(center);
    for (var i = 0; i < 4; i++) {
      await tester.sendEventToBinding(mouse.scroll(const Offset(0, 100)));
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.pumpAndSettle();
    expect(front(tester, list), 4);
  });

  testWidgets('notch after notch, the records never stop or jump', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    tester.view.physicalSize = const Size(1400, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final list = albums(30);
    await tester.pumpWidget(app(list));
    final mouse = TestPointer(1, PointerDeviceKind.mouse)
      ..hover(tester.getCenter(find.byType(AlbumCrate)));
    final dynamic crate = tester.state(find.byType(AlbumCrate));
    double x() => crate.page as double;
    final steps = <double>[];
    var last = x();
    for (var frame = 0; frame < 20; frame++) {
      if (frame % 6 == 0) await tester.sendEventToBinding(mouse.scroll(const Offset(0, 100)));
      await tester.pump(const Duration(milliseconds: 16));
      steps.add(x() - last);
      last = x();
    }
    // Always forward, and no frame moves much more than the one before.
    for (var i = 1; i < steps.length; i++) {
      expect(steps[i], greaterThan(0), reason: '$steps');
      expect((steps[i] - steps[i - 1]).abs(), lessThan(0.06), reason: '$steps');
    }
    await tester.pumpAndSettle();
    expect(front(tester, list), 4);
    debugDefaultTargetPlatformOverride = null;
  });

  test('momentum: faster flicks travel further, always at least one record', () {
    expect(momentumTarget(page: 3, recordsPerSecond: 1), 4);
    expect(momentumTarget(page: 3, recordsPerSecond: -1), 2);
    expect(momentumTarget(page: 0, recordsPerSecond: 10), 5);
    expect(momentumTarget(page: 0, recordsPerSecond: 20), 10);
    expect(momentumTarget(page: 10, recordsPerSecond: -20), 0);
  });
}
