import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../core/theme.dart';

/// "Now playing": red bars that bounce while the song plays, each at its own
/// pace, like a level meter; still (and low) while it is paused.
class PlayingBars extends StatefulWidget {
  const PlayingBars({super.key, required this.playing, this.size = 20, this.color});

  final bool playing;
  final double size;
  final Color? color;

  @override
  State<PlayingBars> createState() => _PlayingBarsState();
}

class _PlayingBarsState extends State<PlayingBars> with SingleTickerProviderStateMixin {
  // One slow cycle; each bar moves at its own multiple of it, so together
  // they never look like a loop.
  late final _clock = AnimationController(vsync: this, duration: const Duration(seconds: 6));

  @override
  void initState() {
    super.initState();
    if (widget.playing) _clock.repeat();
  }

  @override
  void didUpdateWidget(PlayingBars old) {
    super.didUpdateWidget(old);
    if (widget.playing && !_clock.isAnimating) {
      _clock.repeat();
    } else if (!widget.playing && _clock.isAnimating) {
      _clock.stop();
    }
  }

  @override
  void dispose() {
    _clock.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Semantics(
    label: widget.playing ? 'In riproduzione' : 'In pausa',
    child: RepaintBoundary(
      child: AnimatedBuilder(
        animation: _clock,
        builder: (context, _) => CustomPaint(
          size: Size.square(widget.size),
          painter: _BarsPainter(
            t: _clock.value,
            playing: widget.playing,
            color: widget.color ?? LpColors.accentBright,
          ),
        ),
      ),
    ),
  );
}

class _BarsPainter extends CustomPainter {
  _BarsPainter({required this.t, required this.playing, required this.color});

  final double t;
  final bool playing;
  final Color color;

  /// Per bar: cycles per clock turn and phase.
  static const _bars = [(11.0, 0.0), (17.0, 1.3), (13.0, 2.6), (19.0, 0.7), (15.0, 2.0)];

  /// Heights while paused: a calm, uneven skyline.
  static const _rest = [0.35, 0.55, 0.3, 0.5, 0.25];

  @override
  void paint(Canvas canvas, Size size) {
    final n = _bars.length;
    final gap = size.width * 0.08;
    final w = (size.width - gap * (n - 1)) / n;
    final paint = Paint()..color = color;
    for (var i = 0; i < n; i++) {
      final (speed, phase) = _bars[i];
      double h;
      if (playing) {
        // Two waves mixed, so each bar wanders instead of ticking.
        final a = math.sin(t * 2 * math.pi * speed + phase);
        final b = math.sin(t * 2 * math.pi * speed * 0.53 + phase * 1.7);
        h = 0.2 + 0.8 * ((a * 0.65 + b * 0.35) * 0.5 + 0.5);
      } else {
        h = _rest[i];
      }
      final barH = size.height * h;
      canvas.drawRect(Rect.fromLTWH(i * (w + gap), size.height - barH, w, barH), paint);
    }
  }

  @override
  bool shouldRepaint(_BarsPainter old) =>
      old.t != t || old.playing != playing || old.color != color;
}
