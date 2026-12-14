import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The tone, like the knobs on an amplifier: bass, mids and treble, in dB
/// from [minDb] to [maxDb]; 0 leaves the sound as it is.
@immutable
class EqSettings {
  const EqSettings({this.bass = 0, this.mid = 0, this.treble = 0});

  static const minDb = -10.0;
  static const maxDb = 10.0;

  final double bass;
  final double mid;
  final double treble;

  bool get isFlat => bass == 0 && mid == 0 && treble == 0;

  EqSettings copyWith({double? bass, double? mid, double? treble}) =>
      EqSettings(bass: bass ?? this.bass, mid: mid ?? this.mid, treble: treble ?? this.treble);

  /// mpv's audio filter chain ('af'): one FFmpeg `equalizer` per band (the
  /// only audio filter the Windows and iPhone engines include: with any other
  /// nothing plays). Empty when flat.
  String get mpvFilter {
    String band(double hz, double octaves, double db) =>
        'lavfi=[equalizer=f=${hz.round()}:t=o:w=$octaves:g=${db.toStringAsFixed(1)}]';
    return [
      if (bass != 0) band(90, 2, bass),
      if (mid != 0) band(1000, 2, mid),
      if (treble != 0) band(9000, 2, treble),
    ].join(',');
  }

  @override
  bool operator ==(Object other) =>
      other is EqSettings && other.bass == bass && other.mid == mid && other.treble == treble;

  @override
  int get hashCode => Object.hash(bass, mid, treble);
}

/// Ready-made sounds, like the presets of a hi-fi.
enum EqPreset {
  flat('Piatto', EqSettings()),
  bass('Bassi potenti', EqSettings(bass: 6, mid: -1, treble: 1)),
  vocal('Voce', EqSettings(bass: -2, mid: 4, treble: 2)),
  warm('Vinile caldo', EqSettings(bass: 3, mid: 1, treble: -3)),
  bright('Brillante', EqSettings(bass: -1, mid: 1, treble: 5));

  const EqPreset(this.label, this.settings);
  final String label;
  final EqSettings settings;

  /// The preset these settings are, if any.
  static EqPreset? of(EqSettings s) => values.where((p) => p.settings == s).firstOrNull;
}

/// The equalizer, saved between launches. The player applies it.
final equalizerProvider = NotifierProvider<EqualizerController, EqSettings>(
  EqualizerController.new,
);

class EqualizerController extends Notifier<EqSettings> {
  static const _bassKey = 'eq.bass';
  static const _midKey = 'eq.mid';
  static const _trebleKey = 'eq.treble';

  Timer? _saveTimer;

  @override
  EqSettings build() {
    unawaited(_load());
    ref.onDispose(() => _saveTimer?.cancel());
    return const EqSettings();
  }

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = EqSettings(
        bass: prefs.getDouble(_bassKey) ?? 0,
        mid: prefs.getDouble(_midKey) ?? 0,
        treble: prefs.getDouble(_trebleKey) ?? 0,
      );
      if (ref.mounted && state.isFlat) state = saved;
    } catch (e) {
      debugPrint('Equalizer not loaded: $e');
    }
  }

  void set(EqSettings value) {
    double clamp(double v) =>
        (v.clamp(EqSettings.minDb, EqSettings.maxDb) * 2).roundToDouble() / 2; // 0.5 dB steps
    state = EqSettings(bass: clamp(value.bass), mid: clamp(value.mid), treble: clamp(value.treble));
    // Turning a knob changes it many times a second: save once it stops.
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(milliseconds: 600), _save);
  }

  void preset(EqPreset preset) => set(preset.settings);

  Future<void> _save() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setDouble(_bassKey, state.bass);
      await prefs.setDouble(_midKey, state.mid);
      await prefs.setDouble(_trebleKey, state.treble);
    } catch (e) {
      debugPrint('Equalizer not saved: $e');
    }
  }
}
