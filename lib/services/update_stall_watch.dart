import 'dart:async';
import 'dart:io';

/// Timer tanpa progres: timer sekali pakai, tiap menerima satu blok data direset — hanya "berkala
/// [timeout] tidak menerima byte apa pun" baru dianggap macet.
///
/// Jangan kembali ke `Timer.periodic`: itu akan terdegradasi menjadi "seluruh unduhan harus selesai dalam timeout",
/// Yang lambat atau paket besar selalu diputus (issue #114).
class StallWatch {
  StallWatch(this._timeout, this._done);

  final Duration _timeout;

  /// Completer yang gagal setelah waktu habis.
  final Completer<void> _done;

  Timer? _timer;

  /// Menerima data: reset timer.
  void touch() {
    _timer?.cancel();
    _timer = Timer(_timeout, () {
      if (!_done.isCompleted) {
        _done.completeError(const SocketException('download stalled'));
      }
    });
  }

  void cancel() => _timer?.cancel();
}
