import 'package:flutter_test/flutter_test.dart';
import 'package:apexduanju/player/playback_health.dart';

import 'support/fake_clock.dart';

void main() {
  late FakeClock clock;
  late PlaybackHealth health;

  setUp(() {
    clock = FakeClock();
    health = PlaybackHealth();
  });

  bool check({
    required Duration position,
    bool playing = true,
    bool foreground = true,
  }) {
    return health.stalled(
      position: position,
      playing: playing,
      foreground: foreground,
      now: clock.now(),
    );
  }

  test('Panggilan pertama hanya mencatat baseline, belum menilai stagnan', () {
    expect(check(position: const Duration(seconds: 5)), isFalse);
  });

  test('Progres bergerak me-reset timer', () {
    expect(check(position: Duration.zero), isFalse);
    clock.advance(const Duration(seconds: 19));
    expect(check(position: const Duration(seconds: 1)), isFalse);
    clock.advance(const Duration(seconds: 19));
    expect(check(position: const Duration(seconds: 1)), isFalse);
  });

  test('Sedang memutar di foreground, progres diam 20 detik dinilai stagnan', () {
    expect(check(position: Duration.zero), isFalse);
    clock.advance(PlaybackHealth.stallTimeout - const Duration(seconds: 1));
    expect(check(position: Duration.zero), isFalse);
    clock.advance(const Duration(seconds: 1));
    expect(check(position: Duration.zero), isTrue);
  });

  test('Pause atau background tidak dinilai stagnan', () {
    expect(check(position: Duration.zero, playing: false), isFalse);
    clock.advance(const Duration(seconds: 30));
    expect(check(position: Duration.zero, playing: false), isFalse);

    health.reset();
    expect(check(position: Duration.zero, foreground: false), isFalse);
    clock.advance(const Duration(seconds: 30));
    expect(check(position: Duration.zero, foreground: false), isFalse);
  });

  test('reset menghapus baseline', () {
    expect(check(position: Duration.zero), isFalse);
    clock.advance(const Duration(seconds: 30));
    health.reset();
    expect(check(position: Duration.zero), isFalse);
  });
}
