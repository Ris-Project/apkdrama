import 'dart:async';

import 'package:flutter/foundation.dart';

/// Mode timer.
enum SleepTimerMode {
  /// Tutup setelah countdown selesai.
  countdown,

  /// Menutup aplikasi setelah episode ini selesai diputar secara alami.
  episodeEnd,
}

/// Status timer sedang berjalan; null berarti tidak aktif.
@immutable
class SleepTimerState {
  /// Countdown: [total] adalah durasi yang ditetapkan (panel menampilkan item terpilih berdasarkan ini), [remaining] adalah waktu yang tersisa.
  const SleepTimerState.countdown(this.total, this.remaining)
    : mode = SleepTimerMode.countdown;

  /// Setelah episode ini selesai: tidak ada hitung mundur.
  const SleepTimerState.episodeEnd()
    : mode = SleepTimerMode.episodeEnd,
      total = Duration.zero,
      remaining = Duration.zero;

  final SleepTimerMode mode;
  final Duration total;

  /// Waktu tersisa, dibulatkan ke atas per detik: detik terakhir sebelum habis menampilkan 00:01, tidak akan muncul 00:00 lebih dulu.
  final Duration remaining;

  /// apakah ini adalah 'setelah episode ini selesai'.
  bool get stopsAtEpisodeEnd => mode == SleepTimerMode.episodeEnd;

  /// Nilai sama: tick berulang pada detik yang sama tidak akan membuat [ValueNotifier] memberi notifikasi berulang.
  @override
  bool operator ==(Object other) =>
      other is SleepTimerState &&
      other.mode == mode &&
      other.total == total &&
      other.remaining == remaining;

  @override
  int get hashCode => Object.hash(mode, total, remaining);

  @override
  String toString() => 'SleepTimerState($mode, $remaining/$total)';
}

/// Tujuan setelah episode ini selesai secara alami.
enum EpisodeEndAction {
  /// Berhenti di akhir episode (pemutaran otomatis dimatikan, dan tidak ada timer).
  none,

  /// Putar otomatis episode berikutnya.
  advance,

  /// Penutupan otomatis dipilih 'setelah episode ini selesai': hentikan pemutaran dan keluar.
  closeForSleepTimer,
}

/// Apa yang dilakukan saat episode ini selesai: "putar sampai episode ini habis" dari timer diprioritaskan di atas auto maraton.
EpisodeEndAction episodeEndAction({
  required bool autoPlay,
  required bool sleepTimerStopsAtEpisodeEnd,
}) {
  if (sleepTimerStopsAtEpisodeEnd) {
    return EpisodeEndAction.closeForSleepTimer;
  }
  return autoPlay ? EpisodeEndAction.advance : EpisodeEndAction.none;
}

/// Timer halaman putar: saat countdown habis, atau "putar sampai episode ini habis", pemanggil menghentikan pemutaran dan keluar.
///
/// Countdown dihitung menurut waktu tenggat wall-clock, bukan dikurangi per tick: saat app ke background atau sistem sleep
/// Timer Dart bisa tertunda, tick pertama setelah pemulihan tetap menilai waktunya menurut waktu nyata, tick yang terlewat
/// tick tidak membuat pemutaran bertahan lebih lama.
class SleepTimer {
  /// [now] adalah waktu dinding (dalam pengujian diganti jam palsu); [onElapsed] dipanggil sekali saat hitung mundah selesai.
  SleepTimer({required this.now, required this.onElapsed});

  /// Interval refresh countdown. Hanya menentukan granularitas waktu yang tersisa, waktu habis ditentukan oleh jam dinding.
  static const Duration tickInterval = Duration(seconds: 1);

  final DateTime Function() now;
  final VoidCallback onElapsed;
  final ValueNotifier<SleepTimerState?> _state =
      ValueNotifier<SleepTimerState?>(null);
  Timer? _ticker;
  DateTime? _deadline;
  Duration _total = Duration.zero;

  ValueListenable<SleepTimerState?> get state => _state;

  /// apakah dalam keadaan 'setelah episode ini selesai': ketika episode selesai diputar secara alami, halaman pemutaran akan keluar berdasarkan ini alih-alih memindah ke episode berikutnya.
  bool get stopsAtEpisodeEnd => _state.value?.stopsAtEpisodeEnd ?? false;

  /// Memulai hitung mundur; durasi non-positif dianggap langsung habis. Akan menimpa timer apa pun yang sedang berlangsung.
  void startCountdown(Duration duration) {
    _disarm();
    if (duration <= Duration.zero) {
      _fire();
      return;
    }
    _total = duration;
    _deadline = now().add(duration);
    _state.value = SleepTimerState.countdown(duration, duration);
    _ticker = Timer.periodic(tickInterval, (_) => _tick());
  }

  /// Ubah menjadi 'tutup setelah episode ini selesai'; akan membatalkan hitung mundar yang sedang berlangsung.
  void armUntilEpisodeEnd() {
    _disarm();
    _state.value = const SleepTimerState.episodeEnd();
  }

  void cancel() {
    _disarm();
    _state.value = null;
  }

  /// Hentikan tick dan hapus waktu akhir; tidak mengubah status eksternal.
  void _disarm() {
    _ticker?.cancel();
    _ticker = null;
    _deadline = null;
  }

  void _tick() {
    final DateTime? deadline = _deadline;
    if (deadline == null) {
      return;
    }
    final Duration remaining = deadline.difference(now());
    if (remaining <= Duration.zero) {
      _fire();
      return;
    }
    // Menggunakan mikrodetik: memotong ke milidetik akan membuat sisa kurang dari 1ms dihitung sebagai 0, menampilkan 00:00 lebih cepat.
    final int wholeSeconds = (remaining.inMicroseconds / 1000000).ceil();
    _state.value = SleepTimerState.countdown(
      _total,
      Duration(seconds: wholeSeconds),
    );
  }

  /// Waktu habis: kembali ke status tidak aktif dan beri tahu pemanggil; waktu akhir sudah dihapus, tidak akan terpicu lagi.
  void _fire() {
    _disarm();
    _state.value = null;
    onElapsed();
  }

  void dispose() {
    _disarm();
    _state.dispose();
  }
}
