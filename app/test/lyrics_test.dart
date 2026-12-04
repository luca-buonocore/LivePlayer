import 'package:flutter_test/flutter_test.dart';
import 'package:liveplayer/features/player/lyrics.dart';

void main() {
  test('LRC lines in time order, repeated lines at each time', () {
    final lines = parseLrc('[00:12.50] Seconda\n[00:01.00][00:20.00] Ritornello\nsenza tempo\n');
    expect([for (final l in lines) l.text], ['Ritornello', 'Seconda', 'Ritornello']);
    expect(lines[1].at, const Duration(milliseconds: 12500));
    expect(currentLine(lines, Duration.zero), -1);
    expect(currentLine(lines, const Duration(seconds: 13)), 1);
    expect(currentLine(lines, const Duration(minutes: 1)), 2);
  });
}
