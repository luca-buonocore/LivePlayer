import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme.dart';
import '../../widgets/lp_sheet.dart';
import 'equalizer.dart';

/// "Suono": the bass, mids and treble knobs, and the ready-made sounds.
Future<void> showEqualizer(BuildContext context) => showLpSheet<void>(
  context: context,
  title: 'Suono',
  builder: (context) => const SafeArea(child: _EqualizerPanel()),
);

class _EqualizerPanel extends ConsumerWidget {
  const _EqualizerPanel();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final eq = ref.watch(equalizerProvider);
    final ctl = ref.read(equalizerProvider.notifier);
    final current = EqPreset.of(eq);
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: [
              Knob(
                label: 'Bassi',
                value: eq.bass,
                onChanged: (v) => ctl.set(eq.copyWith(bass: v)),
              ),
              Knob(
                label: 'Medi',
                value: eq.mid,
                onChanged: (v) => ctl.set(eq.copyWith(mid: v)),
              ),
              Knob(
                label: 'Alti',
                value: eq.treble,
                onChanged: (v) => ctl.set(eq.copyWith(treble: v)),
              ),
            ],
          ),
          const SizedBox(height: 20),
          const Text(
            'PROFILI',
            style: TextStyle(
              fontFamily: LpFonts.label,
              fontSize: 12,
              letterSpacing: 1.4,
              fontWeight: FontWeight.w700,
              color: LpColors.textSecondary,
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final p in EqPreset.values)
                ChoiceChip(
                  label: Text(p.label),
                  selected: p == current,
                  showCheckmark: false,
                  selectedColor: LpColors.accent,
                  side: BorderSide(color: p == current ? LpColors.accent : LpColors.divider),
                  shape: const RoundedRectangleBorder(),
                  onSelected: (_) => ctl.preset(p),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// A rotary knob, like an amplifier's: drag down (or right) to turn it up,
/// double tap to put it back to 0. The value is in dB.
class Knob extends StatefulWidget {
  const Knob({
    super.key,
    required this.label,
    required this.value,
    required this.onChanged,
    this.min = EqSettings.minDb,
    this.max = EqSettings.maxDb,
    this.size = 92,
  });

  final String label;
  final double value;
  final ValueChanged<double> onChanged;
  final double min;
  final double max;
  final double size;

  @override
  State<Knob> createState() => _KnobState();
}

class _KnobState extends State<Knob> {
  /// The value while dragging (not yet rounded by the controller).
  double? _dragging;

  /// How far to drag for the whole range.
  static const _travel = 220.0;

  void _drag(DragUpdateDetails d) {
    final from = _dragging ?? widget.value;
    // A downward or rightward finger movement turns the knob clockwise and
    // increases the level. This also matches the natural touch direction on iOS.
    final delta = (d.delta.dx + d.delta.dy) / _travel * (widget.max - widget.min);
    final next = (from + delta).clamp(widget.min, widget.max);
    // A small click when crossing 0, like a knob with a centre detent.
    if (from.sign != next.sign && next.abs() < 1) HapticFeedback.selectionClick();
    setState(() => _dragging = next);
    widget.onChanged(next);
  }

  void _step(double by) =>
      widget.onChanged((widget.value + by).clamp(widget.min, widget.max).toDouble());

  @override
  Widget build(BuildContext context) {
    final value = _dragging ?? widget.value;
    final text = value == 0
        ? '0 dB'
        : '${value > 0 ? '+' : '−'}${value.abs().toStringAsFixed(value.abs() % 1 == 0 ? 0 : 1)} dB';
    return Semantics(
      label: widget.label,
      value: text,
      increasedValue: '+1 dB',
      decreasedValue: '−1 dB',
      onIncrease: () => _step(1),
      onDecrease: () => _step(-1),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          MouseRegion(
            cursor: SystemMouseCursors.resizeUpDown,
            child: Listener(
              // The mouse wheel turns it too.
              onPointerSignal: (e) {
                if (e is PointerScrollEvent) _step(e.scrollDelta.dy < 0 ? 0.5 : -0.5);
              },
              child: GestureDetector(
                onPanUpdate: _drag,
                onPanEnd: (_) => setState(() => _dragging = null),
                onDoubleTap: () => widget.onChanged(0),
                child: CustomPaint(
                  size: Size.square(widget.size),
                  painter: _KnobPainter((value - widget.min) / (widget.max - widget.min)),
                ),
              ),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            widget.label.toUpperCase(),
            style: const TextStyle(
              fontFamily: LpFonts.label,
              fontSize: 12,
              letterSpacing: 1.4,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            text,
            style: TextStyle(
              fontSize: 13,
              fontFeatures: const [FontFeature.tabularFigures()],
              color: value == 0 ? LpColors.textSecondary : LpColors.accentBright,
            ),
          ),
        ],
      ),
    );
  }
}

/// The knob: a ring of ticks over 270 degrees, the red arc from the centre
/// (0 dB) to the value, a dark cap with a pointer line.
class _KnobPainter extends CustomPainter {
  _KnobPainter(this.t);

  /// 0 = minimum, 0.5 = 0 dB, 1 = maximum.
  final double t;

  static const _start = math.pi * 0.75; // bottom left
  static const _sweep = math.pi * 1.5;

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final r = size.shortestSide / 2;

    // Ticks.
    final tick = Paint()
      ..color = LpColors.divider
      ..strokeWidth = 1.5
      ..strokeCap = StrokeCap.round;
    for (var i = 0; i <= 20; i++) {
      final a = _start + _sweep * i / 20;
      final long = i % 5 == 0;
      canvas.drawLine(
        c + Offset(math.cos(a), math.sin(a)) * (r - (long ? 9 : 6)),
        c + Offset(math.cos(a), math.sin(a)) * (r - 1),
        tick,
      );
    }

    // The amount, from 0 dB.
    final arcRect = Rect.fromCircle(center: c, radius: r - 13);
    canvas.drawArc(
      arcRect,
      _start,
      _sweep,
      false,
      Paint()
        ..color = LpColors.surfaceHigh
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3,
    );
    final mid = _start + _sweep / 2;
    final at = _start + _sweep * t;
    canvas.drawArc(
      arcRect,
      math.min(mid, at),
      (at - mid).abs(),
      false,
      Paint()
        ..color = LpColors.accentBright
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeWidth = 3,
    );

    // The cap.
    final capR = r - 20;
    canvas.drawCircle(
      c + const Offset(0, 3),
      capR,
      Paint()
        ..color = Colors.black.withValues(alpha: 0.5)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 5),
    );
    canvas.drawCircle(
      c,
      capR,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF3A3A3A), Color(0xFF161616)],
        ).createShader(Rect.fromCircle(center: c, radius: capR)),
    );
    // Knurled edge.
    final edge = Paint()
      ..color = Colors.white.withValues(alpha: 0.06)
      ..strokeWidth = 1;
    for (var i = 0; i < 48; i++) {
      final a = math.pi * 2 * i / 48;
      canvas.drawLine(
        c + Offset(math.cos(a), math.sin(a)) * (capR - 4),
        c + Offset(math.cos(a), math.sin(a)) * capR,
        edge,
      );
    }
    // The pointer.
    canvas.drawLine(
      c + Offset(math.cos(at), math.sin(at)) * (capR * 0.25),
      c + Offset(math.cos(at), math.sin(at)) * (capR - 7),
      Paint()
        ..color = t == 0.5 ? LpColors.textPrimary : LpColors.accentBright
        ..strokeWidth = 3
        ..strokeCap = StrokeCap.round,
    );
  }

  @override
  bool shouldRepaint(_KnobPainter old) => old.t != t;
}

/// The "Suono" button's icon: a small knob (ring of ticks, cap, pointer),
/// sized and colored like an [Icon].
class KnobIcon extends StatelessWidget {
  const KnobIcon({super.key, this.size, this.color});

  final double? size;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final theme = IconTheme.of(context);
    final side = size ?? theme.size ?? 24;
    return CustomPaint(
      size: Size.square(side),
      painter: _KnobIconPainter(color ?? theme.color ?? LpColors.textPrimary),
    );
  }
}

class _KnobIconPainter extends CustomPainter {
  _KnobIconPainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.shortestSide / 24;
    final c = size.center(Offset.zero);
    final line = Paint()
      ..color = color
      ..strokeWidth = 1.6 * s
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;
    // Ticks over 270 degrees, like the big knobs.
    for (var i = 0; i <= 6; i++) {
      final a = math.pi * 0.75 + math.pi * 1.5 * i / 6;
      final dir = Offset(math.cos(a), math.sin(a));
      canvas.drawLine(c + dir * 9.2 * s, c + dir * 11.2 * s, line);
    }
    // The cap and its pointer (turned up a little).
    canvas.drawCircle(c, 6.4 * s, line);
    const at = math.pi * 1.5 + 0.6;
    final dir = Offset(math.cos(at), math.sin(at));
    canvas.drawLine(c + dir * 1.6 * s, c + dir * 5 * s, line..strokeWidth = 2 * s);
  }

  @override
  bool shouldRepaint(_KnobIconPainter old) => old.color != color;
}
