import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../providers.dart';
import 'library_logic.dart';

/// Going through the albums one by one, with the wheel, a finger or the
/// mouse, and having their covers ready: shared by the stack of records
/// and the list of names.
mixin AlbumFlip<T extends ConsumerStatefulWidget>
    on ConsumerState<T>, SingleTickerProviderStateMixin<T> {
  List<AlbumGroup> get albums;

  /// Where it is, in albums: 2.5 is halfway from the third to the fourth.
  /// Moved by the finger, or by a spring towards [_target] that can be given
  /// another one on the way: nothing stops or starts again.
  late final position = ValueNotifier(0.0)..addListener(_moved);
  late final _spring = createTicker(_tick);
  double _target = 0;
  double _speed = 0; // albums per second
  double _rate = _step;
  Duration _lastTick = Duration.zero;

  /// The album in front.
  late final front = ValueNotifier(0);

  /// Where the wheel is heading.
  double _wheelTarget = 0;
  DateTime _lastWheel = DateTime.fromMillisecondsSinceEpoch(0);
  Timer? _wheelRest;

  /// How quickly the spring gets there: a step, and a long glide, which
  /// leaves at the speed of the finger and slows down evenly.
  static const _step = 11.0;
  static const _glide = 4.0;

  /// Pixels of drag per album.
  double perAlbum = 200;

  int get last => math.max(0, albums.length - 1);

  /// The album in front, and how far the next one has come.
  double get page => position.value.clamp(0, last).toDouble();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _loadAround(front.value);
    });
  }

  /// To be called when [albums] changed.
  void albumsChanged() {
    if (position.value > last) position.value = last.toDouble();
  }

  @override
  void dispose() {
    _wheelRest?.cancel();
    _spring.dispose();
    position.dispose();
    front.dispose();
    super.dispose();
  }

  // -- moving -----------------------------------------------------------------------------

  void _moved() {
    final now = page.round();
    if (now == front.value) return;
    front.value = now;
    _loadAround(now);
  }

  /// Brings album [i] to the front.
  void show(int i) => _goTo(_wheelTarget = i.toDouble(), rate: 9);

  /// Goes to [target], from the speed it has now or from [velocity]
  /// (albums per second).
  void _goTo(double target, {double? velocity, double rate = _step}) {
    _target = target.clamp(0, last).toDouble();
    _rate = rate;
    if (velocity != null) _speed = velocity;
    if (_spring.isActive) return;
    _lastTick = Duration.zero;
    unawaited(_spring.start());
  }

  void _stop() {
    _spring.stop();
    _speed = 0;
  }

  /// A critically damped spring: no bounce, whatever the frame rate.
  void _tick(Duration elapsed) {
    var dt = (elapsed - _lastTick).inMicroseconds / 1e6;
    _lastTick = elapsed;
    // The first frame: already on the move when a finger let go.
    if (elapsed == Duration.zero) dt = _speed == 0 ? 0 : 1 / 60;
    final away = page - _target;
    final push = _speed + _rate * away;
    final fade = math.exp(-_rate * dt);
    final next = (away + push * dt) * fade;
    _speed = (_speed - _rate * push * dt) * fade;
    if (next.abs() < 0.0015 && _speed.abs() < 0.02) {
      _stop();
      position.value = _target;
    } else {
      position.value = _target + next;
    }
  }

  /// One album per notch; notches add up, so a fast spin goes over many
  /// albums. The tiny steps of a touchpad move it little by little.
  void wheel(double delta) {
    final now = DateTime.now();
    final going = now.difference(_lastWheel) < const Duration(milliseconds: 350);
    _lastWheel = now;
    final notch = delta.abs() >= 20;
    final from = going || _spring.isActive ? _wheelTarget : page;
    _wheelTarget = ((notch ? from.round() + delta.sign : from + delta / 100))
        .clamp(0, last)
        .toDouble();
    _goTo(_wheelTarget);
    _wheelRest?.cancel();
    if (!notch) {
      _wheelRest = Timer(const Duration(milliseconds: 140), () {
        _goTo(_wheelTarget = _wheelTarget.roundToDouble());
      });
    }
  }

  /// Grabbed: stops any glide still going.
  void dragStart() {
    _wheelRest?.cancel();
    _stop();
  }

  /// Follows the finger, [forward] along the way that brings the next ones.
  void dragBy(double forward) =>
      position.value = (page + forward / perAlbum).clamp(0, last).toDouble();

  /// Settles on an album. After a flick it keeps going, like a scrolled web
  /// page: the faster the flick, the more albums go by, slowing down to a
  /// stop. A slow release snaps to the nearest one.
  void dragEnd(double velocity) {
    final page = this.page;
    final speed = velocity / perAlbum;
    final target =
        (velocity.abs() > 250 ? momentumTarget(page: page, recordsPerSecond: speed) : page.round())
            .clamp(0, last);
    final distance = (target - page).abs();
    _wheelTarget = target.toDouble();
    if (distance <= 1.5) return _goTo(_wheelTarget, velocity: speed);
    // Never so fast that it runs past the target (the last one).
    _goTo(_wheelTarget, velocity: speed, rate: math.max(_glide, speed.abs() / distance));
  }

  // -- covers -----------------------------------------------------------------------------

  /// The covers about to come up are loaded before they do. Whole: loaded
  /// in a smaller size they lose a third of their detail.
  void _loadAround(int at) {
    if (albums.isEmpty) return;
    for (var i = math.max(0, at - 6); i <= math.min(last, at + 6); i++) {
      final path = albums[i].coverSong.coverPath;
      if (path == null) continue;
      final picture = FileImage(File(ref.read(appPathsProvider).absolute(path)));
      unawaited(precacheImage(picture, context, onError: (_, _) {}));
    }
  }
}

/// Where a flick at [recordsPerSecond] ends, from [page]: the stack glides
/// on and slows down like a scrolled page (friction), then stops on a whole
/// record, at least one away from where the finger left it.
int momentumTarget({required double page, required double recordsPerSecond}) {
  // A friction simulation with drag 0.135 travels velocity / ln(1/0.135),
  // about half a second of the starting speed.
  final glide = recordsPerSecond / 2.0;
  final target = (page + glide).round();
  if (recordsPerSecond > 0) return math.max(target, page.floor() + 1);
  return math.min(target, page.ceil() - 1);
}
