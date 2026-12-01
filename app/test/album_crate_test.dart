import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liveplayer/data/db/database.dart';
import 'package:liveplayer/features/library/album_crate.dart';
import 'package:liveplayer/features/library/library_logic.dart';
import 'package:material_ui/material_ui.dart';

Song _song(int id, String album) => Song(
  id: id,
  title: 'Brano $id',
  artist: 'Artista',
  filePath: 'songs/$id.m4a',
  addedAt: DateTime(2026, 12, 1, 10, id),
  album: album,
  albumId: album,
  trackNumber: 1,
);

void main() {
  List<AlbumGroup> albums(int n) =>
      groupAlbums([for (var i = 1; i <= n; i++) _song(i, 'Album $i')]);

  Widget app(List<AlbumGroup> list, {void Function(AlbumGroup)? onOpen}) => MaterialApp(
    home: Scaffold(
      body: AlbumCrate(albums: list, onOpen: onOpen ?? (_) {}),
    ),
  );

  testWidgets('flipping keeps its place, also when the library changes', (tester) async {
    final list = albums(6);
    await tester.pumpWidget(app(list));
    final first = list.first.name;
    expect(find.text(first), findsOneWidget);

    // Flip three records forward, one swipe at a time.
    for (var i = 0; i < 3; i++) {
      await tester.fling(find.byType(PageView), const Offset(-300, 0), 1000);
      await tester.pumpAndSettle();
    }
    final third = list[3].name;
    expect(find.text(third), findsOneWidget);

    // A download finishes: the library rebuilds with one more album.
    await tester.pumpWidget(app([...list, ...albums(7).skip(6)]));
    await tester.pumpAndSettle();
    expect(find.text(third), findsOneWidget);
    expect(find.text(first), findsNothing);
  });

  testWidgets('scrolling up and down flips the records', (tester) async {
    final list = albums(5);
    await tester.pumpWidget(app(list));

    // Scroll down (finger moving up): the next records come forward.
    await tester.drag(find.byType(PageView), const Offset(0, -150));
    await tester.pumpAndSettle();
    expect(find.text(list[1].name), findsOneWidget);
    await tester.fling(find.byType(PageView), const Offset(0, -60), 1000);
    await tester.pumpAndSettle();
    expect(find.text(list[2].name), findsOneWidget);

    // Scroll up: back to the previous one. Also from the title below.
    await tester.fling(find.text(list[2].name), const Offset(0, 60), 1000);
    await tester.pumpAndSettle();
    expect(find.text(list[1].name), findsOneWidget);
  });

  testWidgets('a slow, slightly crooked finger on the cover scrolls too (iPhone)', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    final list = albums(4);
    await tester.pumpWidget(app(list));

    final finger = await tester.startGesture(tester.getCenter(find.byType(PageView)));
    for (var i = 0; i < 40; i++) {
      await finger.moveBy(Offset(i.isEven ? 2 : -1, -4)); // up, wobbling sideways
      await tester.pump(const Duration(milliseconds: 8));
    }
    await finger.up();
    await tester.pumpAndSettle();
    expect(find.text(list[1].name), findsOneWidget);

    // A sideways swipe still works.
    await tester.fling(find.byType(PageView), const Offset(-300, 0), 1000);
    await tester.pumpAndSettle();
    expect(find.text(list[2].name), findsOneWidget);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('tapping the front record opens it', (tester) async {
    final list = albums(3);
    AlbumGroup? opened;
    await tester.pumpWidget(app(list, onOpen: (a) => opened = a));
    await tester.fling(find.byType(PageView), const Offset(-300, 0), 1000);
    await tester.pumpAndSettle();
    await tester.tap(find.byType(PageView));
    expect(opened?.name, list[1].name);
  });
}
