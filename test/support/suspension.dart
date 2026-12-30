import 'package:clock/clock.dart';

/// Suspends the app in a widget test: the time passes without its timers.
class Suspension {
  Duration _away = Duration.zero;

  void suspend(Duration duration) => _away += duration;

  /// Runs [body], whose timers read the time with the suspensions.
  Future<void> run(Future<void> Function() body) {
    final test = clock;
    return withClock(Clock(() => test.now().add(_away)), body);
  }
}
