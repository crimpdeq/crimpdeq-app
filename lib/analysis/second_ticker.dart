import 'dart:async';

import 'package:clock/clock.dart';

/// Counts the seconds of a rest, once a second. The system can suspend the
/// app, which holds the ticks back: the next one then counts all the seconds
/// that passed. By the time of day, as the timers can stop with the phone.
class SecondTicker {
  SecondTicker(this._onSeconds);

  /// Called with the seconds since the last call, usually one.
  final void Function(int seconds) _onSeconds;

  static const _second = Duration(seconds: 1);

  Timer? _timer;
  late DateTime _countedTo;

  /// Counts whole seconds from now, without the part of one before.
  void start() {
    stop();
    _countedTo = clock.now();
    _timer = Timer.periodic(_second, (_) => _tick());
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
  }

  /// Counts the whole seconds passed so far, without waiting for the tick,
  /// so what is timed from now on does not get them.
  void catchUp() {
    if (_timer == null) return;
    final seconds = clock.now().difference(_countedTo).inSeconds;
    if (seconds <= 0) return;
    _countedTo = _countedTo.add(_second * seconds);
    _onSeconds(seconds);
  }

  void _tick() {
    final now = clock.now();
    final passed = now.difference(_countedTo);
    if (passed < -_second) {
      // The phone's clock was set back: only the tick is certain.
      _countedTo = now;
      _onSeconds(1);
      return;
    }
    // Rounded, since a tick comes slightly early or late.
    final seconds = (passed.inMilliseconds / _second.inMilliseconds).round();
    if (seconds <= 0) return;
    _countedTo = _countedTo.add(_second * seconds);
    _onSeconds(seconds);
  }
}
