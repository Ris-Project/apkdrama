/// Deteksi pemutaran stagnan: sedang memutar tapi progres lama tidak bergerak dinilai macet.
/// Murni Dart, sumber waktu di-inject pemanggil, memudahkan test deterministik di bawah FakeClock.
class PlaybackHealth {
  static const Duration stallTimeout = Duration(seconds: 20);

  Duration? _position;
  DateTime? _lastProgress;

  void reset() {
    _position = null;
    _lastProgress = null;
  }

  bool stalled({
    required Duration position,
    required bool playing,
    required bool foreground,
    required DateTime now,
  }) {
    if (!playing || !foreground || position != _position) {
      _position = position;
      _lastProgress = now;
      return false;
    }
    _lastProgress ??= now;
    return now.difference(_lastProgress!) >= stallTimeout;
  }
}
