import 'package:flutter_test/flutter_test.dart';
import 'package:liveplayer/widgets/vinyl_disc.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  var now = 0;
  setUp(() {
    now = 0;
    VinylDisc.debugReset();
    VinylDisc.debugClock = () => now;
  });

  /// Advances the clock of the spin and the frames together.
  Future<void> wait(WidgetTester tester, Duration d) async {
    now += d.inMicroseconds;
    await tester.pump(d);
  }

  /// The angle of each disc on screen, in turns (0..1).
  List<double> angles(WidgetTester tester) => [
    for (final t in tester.widgetList<Transform>(
      find.descendant(of: find.byType(VinylDisc), matching: find.byType(Transform)),
    ))
      _turns(t.transform),
  ];

  Future<void> pump(WidgetTester tester, List<Widget> discs) => tester.pumpWidget(
    MaterialApp(
      home: Center(child: Column(children: discs)),
    ),
  );

  testWidgets('spins while playing and stops where it is on pause', (tester) async {
    await pump(tester, [const VinylDisc(song: null, size: 100, spinning: true)]);
    await wait(tester, const Duration(milliseconds: 900)); // a quarter turn
    final playing = VinylDisc.debugTurns(null);
    expect(playing, closeTo(0.25, 0.01));

    await pump(tester, [const VinylDisc(song: null, size: 100, spinning: false)]);
    await wait(tester, const Duration(seconds: 2));
    expect(VinylDisc.debugTurns(null), closeTo(playing, 0.001)); // paused: same angle

    await pump(tester, [const VinylDisc(song: null, size: 100, spinning: true)]);
    await wait(tester, const Duration(milliseconds: 900));
    expect(VinylDisc.debugTurns(null), closeTo(0.5, 0.01)); // resumes from there
  });

  testWidgets('a new disc of the same song shows the same angle at once', (tester) async {
    // The mini player spins for a while, then the player opens.
    await pump(tester, [const VinylDisc(song: null, size: 40, spinning: true)]);
    await wait(tester, const Duration(milliseconds: 1300));
    await pump(tester, [
      const VinylDisc(song: null, size: 40, spinning: true),
      const VinylDisc(song: null, size: 100, spinning: true),
    ]);
    final [small, big] = angles(tester);
    expect(big, closeTo(small, 1e-9));
    expect(big, greaterThan(0.3)); // not straight
  });
}

double _turns(Matrix4 m) {
  final r = m.getRotation();
  var a = (Offset(r.entry(0, 0), r.entry(1, 0)).direction) / (2 * 3.141592653589793);
  if (a < 0) a += 1;
  return a;
}
