import 'package:flutter_test/flutter_test.dart';
import 'package:liveplayer/features/player/equalizer.dart';

void main() {
  test('flat sends no filter to mpv', () {
    expect(const EqSettings().mpvFilter, '');
    expect(const EqSettings().isFlat, isTrue);
  });

  test('one FFmpeg equalizer per band that is not 0', () {
    const eq = EqSettings(bass: 6, treble: -3);
    expect(
      eq.mpvFilter,
      'lavfi=[equalizer=f=90:t=o:w=2.0:g=6.0],lavfi=[equalizer=f=9000:t=o:w=2.0:g=-3.0]',
    );
  });

  test('presets are recognised from their values', () {
    for (final p in EqPreset.values) {
      expect(EqPreset.of(p.settings), p);
    }
    expect(EqPreset.of(const EqSettings(bass: 1)), isNull);
  });
}
