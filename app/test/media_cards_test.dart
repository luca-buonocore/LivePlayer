import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liveplayer/core/theme.dart';
import 'package:liveplayer/widgets/media_cards.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  Widget app(Widget child) => MaterialApp(
    theme: buildTheme(),
    home: Scaffold(body: child),
  );

  testWidgets('artist row fits picture, name and subtitle (no overflow)', (tester) async {
    await tester.pumpWidget(
      app(
        HorizontalScroller(
          height: 172,
          children: [
            for (var i = 0; i < 3; i++)
              ArtistAvatar(
                name: 'Sfera Ebbasta',
                subtitle: 'Nella libreria',
                image: const SizedBox.square(dimension: 104),
                onTap: () {},
              ),
          ],
        ),
      ),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('vertical mouse wheel scrolls a horizontal row', (tester) async {
    await tester.pumpWidget(
      app(
        HorizontalScroller(
          height: 100,
          children: [for (var i = 0; i < 20; i++) Container(width: 120, color: Colors.red)],
        ),
      ),
    );
    final list = tester.state<ScrollableState>(find.byType(Scrollable));
    expect(list.position.pixels, 0);

    final pointer = TestPointer(1, PointerDeviceKind.mouse);
    final at = tester.getCenter(find.byType(HorizontalScroller));
    await tester.sendEventToBinding(pointer.hover(at));
    await tester.sendEventToBinding(pointer.scroll(const Offset(0, 300)));
    await tester.pump();
    expect(list.position.pixels, greaterThan(0));
  });
}
