import 'package:apexduanju/models/playback.dart';

/// Aksi pemulihan: menurut biaya dari rendah ke tinggi.
///
/// backup reuse alamat cadangan yang sudah diberikan SDK, tidak memakan jatah resolve;
/// refresh membatalkan cache episode ini dan ambil alamat ulang, menghabiskan satu jatah;
/// stop diserahkan ke layer atas menampilkan keadaan error, tidak lagi retry otomatis.
enum PlaybackRecoveryAction { backup, refresh, stop }

/// Keputusan pemulihan dalam satu sesi pemutaran.
///
/// Keputusan dan eksekusi dipisah: di sini hanya memutuskan langkah berikutnya, eksekusinya di PlayerScreen.
/// Dalam satu sesi backup / refresh masing-masing maksimal sekali, menghindari loop retry otomatis tanpa akhir.
class PlaybackRecovery {
  bool _backupTried = false;
  bool _refreshTried = false;

  void reset() {
    _backupTried = false;
    _refreshTried = false;
  }

  PlaybackRecoveryAction next(StreamInfo stream) {
    if (!_backupTried && stream.backupUrl.isNotEmpty) {
      _backupTried = true;
      return PlaybackRecoveryAction.backup;
    }
    if (!_refreshTried) {
      _refreshTried = true;
      return PlaybackRecoveryAction.refresh;
    }
    return PlaybackRecoveryAction.stop;
  }
}
