/// Wall clock yang bisa dimajukan manual: meng-inject `now` untuk `PlayerScreen` / `SleepTimer`.
///
/// Widget test berjalan di FakeAsync, `DateTime.now()` tetap waktu nyata, yang berkaitan dengan timer
/// harus mengganti sumber waktu ke sini.
class FakeClock {
  DateTime _now = DateTime(2026, 11, 26, 23);

  DateTime now() => _now;

  void advance(Duration by) {
    _now = _now.add(by);
  }
}
