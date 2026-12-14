import 'package:flutter/gestures.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liveplayer/core/theme.dart';
import 'package:liveplayer/data/db/database.dart';
import 'package:liveplayer/features/library/album_crate.dart';
import 'package:liveplayer/features/library/album_titles.dart';
import 'package:liveplayer/features/library/library_logic.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  List<AlbumGroup> albums(int n) => groupAlbums([
    for (var i = 1; i <= n; i++)
      Song(
        id: i,
        title: 'Brano $i',
        artist: 'Artista $i',
        filePath: 'songs/$i.m4a',
        addedAt: DateTime(2026, 12, 1, 10, i),
        creditsResolved: false,
        album: 'Album $i',
        albumId: 'a$i',
        trackNumber: 1,
      ),
  ]);

  Future<void> open(
    WidgetTester tester,
    List<AlbumGroup> list, {
    void Function(AlbumGroup)? onOpen,
    void Function(AlbumGroup)? onActions,
    Size size = const Size(1400, 800),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: AlbumTitles(albums: list, onOpen: onOpen ?? (_) {}, onActions: onActions),
          ),
        ),
      ),
    );
  }

  /// The one with its cover shown, alone, and its name in full white.
  int front(WidgetTester tester, List<AlbumGroup> list) {
    final shown = tester.widget<AlbumSleeve>(find.byType(AlbumSleeve)).album;
    final name = tester.widget<Text>(find.text(shown.name));
    expect(name.style!.color, LpColors.textPrimary);
    return list.indexOf(shown);
  }

  testWidgets('the wheel goes through the names, the cover follows', (tester) async {
    final list = albums(40);
    await open(tester, list);
    expect(front(tester, list), 0);
    // The first one is at the top, not halfway down an empty page.
    expect(tester.getCenter(find.text(list[0].name)).dy, lessThan(80));

    final mouse = TestPointer(1, PointerDeviceKind.mouse)
      ..hover(tester.getCenter(find.byType(AlbumTitles)));
    for (var i = 0; i < 20; i++) {
      await tester.sendEventToBinding(mouse.scroll(const Offset(0, 100)));
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.pumpAndSettle();
    expect(front(tester, list), 20);
    expect(tester.getCenter(find.text(list[20].name)).dy, closeTo(400, 30));

    // Never past the last one, which ends at the bottom.
    for (var i = 0; i < 40; i++) {
      await tester.sendEventToBinding(mouse.scroll(const Offset(0, 100)));
    }
    await tester.pumpAndSettle();
    expect(front(tester, list), 39);
    expect(tester.getCenter(find.text(list[39].name)).dy, greaterThan(700));
  });

  testWidgets('everything moves together, without steps, from the first album', (tester) async {
    final list = albums(40);
    await open(tester, list);
    final mouse = TestPointer(1, PointerDeviceKind.mouse)
      ..hover(tester.getCenter(find.byType(AlbumTitles)));
    double y() => tester.getTopLeft(find.text(list[3].name)).dy;
    double white(int i) => tester.widget<Text>(find.text(list[i].name)).style!.color!.a;
    await tester.sendEventToBinding(mouse.scroll(const Offset(0, 100)));
    var lastY = y(), lastWhite = white(1);
    var mixed = 0;
    await tester.pump();
    for (var i = 0; i < 30; i++) {
      await tester.pump(const Duration(milliseconds: 10));
      expect(y(), lessThanOrEqualTo(lastY));
      expect(lastY - y(), lessThan(8));
      expect(white(1) - lastWhite, inInclusiveRange(0, 0.1));
      if (find.byType(AlbumSleeve).evaluate().length == 2) mixed++;
      lastY = y();
      lastWhite = white(1);
    }
    expect(mixed, greaterThan(15));
    await tester.pumpAndSettle();
    expect(front(tester, list), 1);
  });

  testWidgets('a click on a name gets to it, the second one opens it', (tester) async {
    final list = albums(12);
    final opened = <String>[], actions = <String>[];
    await open(
      tester,
      list,
      onOpen: (a) => opened.add(a.name),
      onActions: (a) => actions.add(a.name),
    );
    await tester.tap(find.text(list[4].name));
    await tester.pumpAndSettle();
    expect(front(tester, list), 4);
    expect(opened, isEmpty);
    await tester.tap(find.text(list[4].name));
    await tester.tap(find.byType(AlbumSleeve));
    expect(opened, [list[4].name, list[4].name]);
    await tester.tap(find.text(list[2].name), buttons: kSecondaryButton);
    expect(actions, [list[2].name]);
  });

  testWidgets('dragged, the list follows the pointer', (tester) async {
    final list = albums(30);
    await open(tester, list);
    await tester.drag(find.byType(AlbumTitles), const Offset(0, -300));
    await tester.pumpAndSettle();
    expect(front(tester, list), greaterThan(3));
  });

  testWidgets('few albums, small and large windows', (tester) async {
    for (final size in const [Size(900, 420), Size(1000, 900), Size(1840, 860), Size(2560, 1300)]) {
      for (final n in [1, 3, 25]) {
        await open(tester, albums(n), size: size);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: '$size, $n albums');
      }
    }
  });
}
