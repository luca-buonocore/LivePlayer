import 'package:flutter_test/flutter_test.dart';
import 'package:liveplayer/features/player/audio_engine.dart';
import 'package:liveplayer/features/player/equalizer.dart';

void main() {
  test('flat: no positive gain and the peak limiter is there', () {
    final props = MediaKitEngine.mpvProperties(const EqSettings());
    final af = props['af']!;
    expect(af, contains('alimiter'));
    expect(af, contains('level=disabled')); // no make-up gain
    expect(af, isNot(contains('volume=')));
    expect(af, isNot(contains('equalizer')));
    final limit = double.parse(RegExp(r'limit=([\d.]+)').firstMatch(af)!.group(1)!);
    expect(limit, lessThanOrEqualTo(1.0)); // never above 0 dBFS
    expect(props.containsKey('volume'), isFalse);
  });

  test('the limiter stays after every setEqualizer, also back to flat', () {
    for (final eq in const [
      EqSettings(bass: 10),
      EqSettings(mid: -4, treble: 10),
      EqSettings(),
      EqSettings(treble: 5),
      EqSettings(),
    ]) {
      final af = MediaKitEngine.mpvProperties(eq)['af']!;
      expect(af.endsWith(EqSettings.peakLimiter), isTrue);
    }
  });
}
