import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/format.dart';
import '../../core/theme.dart';
import '../../widgets/vinyl_disc.dart';
import 'player_controller.dart';
import '../usage/usage.dart';

/// The player's record, to turn by hand: turned forward, the song goes
/// forward; back, it goes back (one turn: [secondsPerTurn]).
///
/// Touched, the record lifts a little off the platter (bigger, a deeper
/// shadow) and the music goes on: only turning it moves the song, when it
/// is let go. While it turns the record follows the finger and shows where
/// the song will be.
class DiscScrubber extends ConsumerStatefulWidget {
  const DiscScrubber({super.key, required this.songId, required this.size, required this.child});

  final int songId;

  /// The diameter of the record.
  final double size;
  final Widget child;

  /// A whole turn of the record moves the song by this many seconds.
  static const secondsPerTurn = 20.0;

  @override
  ConsumerState<DiscScrubber> createState() => _DiscScrubberState();
}

class _DiscScrubberState extends ConsumerState<DiscScrubber> {
  bool _lifted = false;
  bool _turning = false;
  double _turns = 0;
  double? _lastAngle;
  Duration _from = Duration.zero;
  Duration _length = Duration.zero;

  Duration get _target {
    final ms = _from.inMilliseconds + _turns * DiscScrubber.secondsPerTurn * 1000;
    // Not past the end: the song would be over at once.
    final last = math.max(0, _length.inMilliseconds - 1500);
    return Duration(milliseconds: ms.clamp(0, last.toDouble()).round());
  }

  double? _angleOf(Offset local) {
    final fromCentre = local - Offset(widget.size / 2, widget.size / 2);
    // Near the spindle the angle jumps around: no turn there.
    if (fromCentre.distance < widget.size * 0.06) return null;
    return math.atan2(fromCentre.dy, fromCentre.dx);
  }

  void _start(DragStartDetails d) {
    _from = ref.read(positionProvider).value ?? Duration.zero;
    _length = ref.read(durationProvider).value ?? Duration.zero;
    _turns = 0;
    _lastAngle = _angleOf(d.localPosition);
    VinylDisc.grab(widget.songId);
    setState(() {
      _turning = true;
      _lifted = true;
    });
  }

  void _update(DragUpdateDetails d) {
    final angle = _angleOf(d.localPosition);
    final last = _lastAngle;
    _lastAngle = angle;
    if (angle == null || last == null) return;
    var delta = angle - last;
    if (delta > math.pi) delta -= 2 * math.pi;
    if (delta < -math.pi) delta += 2 * math.pi;
    final before = _target;
    _turns += delta / (2 * math.pi);
    VinylDisc.turnBy(widget.songId, delta / (2 * math.pi));
    final after = _target;
    // A light tick every 5 seconds of the song, like notches.
    if (before.inSeconds ~/ 5 != after.inSeconds ~/ 5) HapticFeedback.selectionClick();
    setState(() {});
  }

  Future<void> _end() async {
    // A touch without a turn ends here too (cancelled): nothing to do.
    if (!_turning) return;
    VinylDisc.letGo(widget.songId);
    final moved = _turns.abs() > 0.02;
    final target = _target;
    setState(() {
      _turning = false;
      _lifted = false;
    });
    if (!moved) return;
    ref.read(usageProvider).seeked(SeekWith.disc);
    await ref.read(playerControllerProvider.notifier).seek(target);
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.size;
    return Listener(
      onPointerDown: (_) => setState(() => _lifted = true),
      onPointerUp: (_) {
        if (!_turning) setState(() => _lifted = false);
      },
      onPointerCancel: (_) {
        if (!_turning) setState(() => _lifted = false);
      },
      child: RawGestureDetector(
        gestures: {
          TurnRecognizer: GestureRecognizerFactoryWithHandlers<TurnRecognizer>(
            TurnRecognizer.new,
            (r) => r
              ..onStart = _start
              ..onUpdate = _update
              ..onEnd = ((_) => _end())
              ..onCancel = _end,
          ),
        },
        child: AnimatedScale(
          scale: _lifted ? 1.035 : 1,
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
          child: Stack(
            alignment: Alignment.center,
            children: [
              // Lifted, it casts a wider, softer shadow on the platter.
              AnimatedContainer(
                duration: const Duration(milliseconds: 220),
                curve: Curves.easeOutCubic,
                width: s,
                height: s,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: _lifted ? 0.6 : 0),
                      blurRadius: _lifted ? s * 0.08 : 0,
                      spreadRadius: _lifted ? s * 0.01 : 0,
                      offset: _lifted ? Offset(s * 0.02, s * 0.035) : Offset.zero,
                    ),
                  ],
                ),
              ),
              widget.child,
              // Where the song will be, on the label.
              IgnorePointer(
                child: AnimatedOpacity(
                  opacity: _turning ? 1 : 0,
                  duration: const Duration(milliseconds: 180),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                    color: Colors.black.withValues(alpha: 0.72),
                    child: Text(
                      '${formatDuration(_target)} / ${formatDuration(_length)}',
                      style: const TextStyle(
                        fontFamily: LpFonts.label,
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        color: LpColors.textPrimary,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A drag that is the record's as soon as the finger moves (the touch
/// slop, not the larger pan slop): it wins over the page's swipes and its
/// drag down to close.
class TurnRecognizer extends PanGestureRecognizer {
  @override
  bool hasSufficientGlobalDistanceToAccept(PointerDeviceKind pointerDeviceKind, double? deviceTouchSlop) =>
      globalDistanceMoved.abs() > computeHitSlop(pointerDeviceKind, gestureSettings);
}
