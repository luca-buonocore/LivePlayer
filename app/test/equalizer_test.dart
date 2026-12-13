import 'package:flutter_test/flutter_test.dart';
import 'package:liveplayer/features/player/equalizer.dart';

void main() {
  test('flat sends only the peak limiter to mpv', () {
    expect(const EqSettings().mpvFilter, EqSettings.peakLimiter);
    expect(const EqSettings().isFlat, isTrue);
  });

  test('one FFmpeg equalizer per band that is not 0, then the limiter', () {
    const eq = EqSettings(bass: 6, treble: -3);
    expect(
      eq.mpvFilter,
      'lavfi=[equalizer=f=90:t=o:w=2.0:g=6.0],lavfi=[equalizer=f=9000:t=o:w=2.0:g=-3.0],'
      '${EqSettings.peakLimiter}',
    );
  });

  test('with +10 dB the limiter comes after every equalizer', () {
    for (final eq in const [
      EqSettings(bass: 10),
      EqSettings(mid: 10),
      EqSettings(treble: 10),
    ]) {
      final filters = eq.mpvFilter.split(',');
      expect(filters.last, EqSettings.peakLimiter);
      expect(filters.where((f) => f.contains('alimiter')).length, 1);
      expect(filters.take(filters.length - 1).every((f) => f.contains('equalizer')), isTrue);
    }
  });

  test('presets are recognised from their values', () {
    for (final p in EqPreset.values) {
      expect(EqPreset.of(p.settings), p);
    }
    expect(EqPreset.of(const EqSettings(bass: 1)), isNull);
  });
}
