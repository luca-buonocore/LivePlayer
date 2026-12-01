import 'package:flutter_test/flutter_test.dart';
import 'package:liveplayer/widgets/vinyl_disc.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  double turns(WidgetTester tester) =>
      tester.widget<RotationTransition>(find.byType(RotationTransition)).turns.value;

  Future<void> pump(WidgetTester tester, {required bool spinning}) => tester.pumpWidget(
    MaterialApp(
      home: Center(child: VinylDisc(song: null, size: 200, spinning: spinning)),
    ),
  );

  testWidgets('spins while playing and stops where it is on pause', (tester) async {
    await pump(tester, spinning: true);
    await tester.pump(const Duration(milliseconds: 900)); // a quarter turn
    final playing = turns(tester);
    expect(playing, closeTo(0.25, 0.02));

    await pump(tester, spinning: false);
    await tester.pump(const Duration(seconds: 2));
    expect(turns(tester), closeTo(playing, 0.001)); // paused: same angle

    await pump(tester, spinning: true);
    await tester.pump(const Duration(milliseconds: 900));
    expect(turns(tester), closeTo(0.5, 0.02)); // resumes from there
  });
}
