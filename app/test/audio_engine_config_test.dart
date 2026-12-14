import 'package:flutter_test/flutter_test.dart';
import 'package:liveplayer/features/player/equalizer.dart';

void main() {
  test('only filters that the audio engines include', () {
    // The builds of libmpv for Windows and iPhone come with no other audio
    // filter: with one they do not know (`alimiter`), nothing plays at all.
    const known = {'equalizer'};
    for (final eq in const [
      EqSettings(),
      EqSettings(bass: 10),
      EqSettings(bass: 10, mid: -4, treble: 10),
    ]) {
      final used = RegExp(r'lavfi=\[(\w+)').allMatches(eq.mpvFilter).map((m) => m.group(1));
      expect(known.containsAll(used), isTrue, reason: eq.mpvFilter);
    }
    expect(const EqSettings().mpvFilter, isEmpty);
  });
}
