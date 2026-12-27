import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../services/diagnostic_log.dart';
import 'video_output.dart';

/// Pintu masuk pemutaran: halaman putar normal, atau feed rekomendasi "Nonton Drama".
enum PlayerEntry { playerScreen, watchFeed }

/// Peran pemutar di dalam pintu masuk: jalur yang sedang diputar, atau jalur kedua yang menghangatkan untuk episode berikutnya.
enum PlayerRole { main, preload }

/// Kategori tetap kegagalan mulai stream; teks error asli dan kode API sama sekali tidak masuk log.
enum PlayerOpenFailure {
  api,
  noStream,
  noOutput,
  unsupported,
  firstFrame,
  exception,
}

/// Klasifikasi error yang dilaporkan pemutar, hanya untuk log, tidak dipakai sebagai teks yang ditampilkan.
enum PlayerErrorKind { open, auth, network, decode, audio, other }

/// Mengelompokkan teks error mpv / layer media; teks hanya untuk menentukan kategori, sama sekali tidak ditulis ke log.
PlayerErrorKind classifyPlayerErrorText(
  String text, {
  required PlayerErrorKind fallback,
}) {
  final String value = text.toLowerCase();
  for (final (PlayerErrorKind kind, List<String> keys) in _errorKeys) {
    if (keys.any(value.contains)) {
      return kind;
    }
  }
  return fallback;
}

const List<(PlayerErrorKind, List<String>)> _errorKeys = [
  (PlayerErrorKind.decode, ['codec', 'decode', 'bytevc2']),
  (PlayerErrorKind.auth, ['401', '403', 'forbidden', 'unauthorized']),
  (PlayerErrorKind.network, ['timeout', 'connection', 'network', 'tcp']),
  (PlayerErrorKind.audio, ['ao/', 'audio', 'device']),
  (PlayerErrorKind.open, ['open', 'load']),
];

/// Probe diagnostik satu jalur pemutar: hanya berlangganan event stream, mencatat satu entri di titik tetap, tidak memulai timer;
/// Nama event dan nama field tetap, nilainya hanya boolean / angka / enum bawaan, teks asli mpv tidak ditulis ke disk.
class PlayerProbe {
  PlayerProbe._(
    this._player, {
    required this._log,
    required this._now,
    required this.number,
    required this._entry,
    required this._role,
  });

  /// Interval snapshot progres: satu setiap 15s, drama pendek 25 menit kira-kira 100 entri.
  static const Duration _gap = Duration(seconds: 15);

  final Player _player;
  final DiagnosticLog _log;
  final DateTime Function() _now;
  final PlayerEntry _entry;

  /// ID pemutar dalam proses ini, field `player` di log.
  final int number;
  PlayerRole _role;
  final List<StreamSubscription<Object?>> _subs =
      <StreamSubscription<Object?>>[];
  DateTime? _snappedAt;
  DateTime? _erroredAt;
  PlayerErrorKind? _erroredKind;
  (int, int, int) _size = (0, 0, 0);
  bool _released = false;

  void listen() {
    _subs.addAll(<StreamSubscription<Object?>>[
      _player.stream.playing.listen(
        (bool playing) =>
            _emit('player_playing', <String, Object>{'playing': playing}),
      ),
      _player.stream.buffering.listen(
        (bool buffering) => _emit('player_buffering', <String, Object>{
          'buffering': buffering,
          'position_s': _player.state.position.inSeconds,
          'buffer_s': _player.state.buffer.inSeconds,
        }),
      ),
      _player.stream.videoParams.listen(_onVideoParams),
      _player.stream.position.listen(_onPosition),
      _player.stream.error.listen(
        (String message) => _onError(
          'player_error',
          classifyPlayerErrorText(message, fallback: PlayerErrorKind.open),
        ),
      ),
      _player.stream.log.listen((PlayerLog event) {
        if (event.level.contains('error')) {
          _onError(
            'player_log_error',
            classifyPlayerErrorText(
              event.text,
              fallback: PlayerErrorKind.other,
            ),
          );
        }
      }),
    ]);
  }

  /// Setelah pemutar pra-muat dipromosikan menjadi pemutar utama, peristiwa berikutnya akan dicatat peran baru.
  void setRole(PlayerRole role) {
    if (role != _role) {
      _role = role;
      _emit('player_role', <String, Object>{'role': role});
    }
  }

  /// Catat satu peristiwa yang terkait dengan pemutar ini, secara otomatis dengan nomor, akses, dan peran.
  void note(String event, [Map<String, Object> fields = const {}]) =>
      _emit(event, fields);

  /// Dilepaskan bersama pemutar: berhenti berlangganan dan catat titik pelepasan, tidak menulis event lagi setelahnya.
  void release() {
    if (_released) {
      return;
    }
    for (final StreamSubscription<Object?> sub in _subs) {
      unawaited(sub.cancel());
    }
    _subs.clear();
    _emit('player_released');
    _released = true;
  }

  void _emit(String event, [Map<String, Object> fields = const {}]) {
    if (!_released) {
      _log.record(event, <String, Object>{
        'player': number,
        'entry': _entry,
        'role': _role,
        ...fields,
      });
    }
  }

  /// Ukuran video: menampilkan ukuran terlebih dahulu, kemudian menghitung orientasi sebenarnya berdasarkan sudut rotasi.
  void _onVideoParams(VideoParams params) {
    int width = params.dw ?? 0;
    int height = params.dh ?? 0;
    if (width <= 0 || height <= 0) {
      width = params.w ?? 0;
      height = params.h ?? 0;
    }
    final int rotate = params.rotate ?? 0;
    if (rotate % 180 != 0) {
      (width, height) = (height, width);
    }
    if ((width, height, rotate) == _size) {
      return;
    }
    _size = (width, height, rotate);
    _emit('player_video_size', <String, Object>{
      'width': width,
      'height': height,
      'rotate': rotate,
    });
  }

  /// Snapshot progres/cache: event lokasi sangat sering, dibatasi menurut [_gap].
  void _onPosition(Duration position) {
    final DateTime at = _now();
    if (_snappedAt != null && at.difference(_snappedAt!) < _gap) {
      return;
    }
    _snappedAt = at;
    _emit('player_snapshot', <String, Object>{
      'position_s': position.inSeconds,
      'buffer_s': _player.state.buffer.inSeconds,
      'buffering': _player.state.buffering,
    });
  }

  void _onError(String event, PlayerErrorKind kind) {
    final DateTime at = _now();
    if (kind == _erroredKind &&
        _erroredAt != null &&
        at.difference(_erroredAt!) < _gap) {
      return;
    }
    _erroredKind = kind;
    _erroredAt = at;
    _emit(event, <String, Object>{'kind': kind});
  }
}

/// Instance pemutar dan output videonya; [controller] null saat tidak ada output video native.
///
/// [probe] bernilai null saat diagnostik tidak diaktifkan, layar memakainya memperbarui karakter, dilepas bersama pemutar.
typedef PlayerBundle = ({
  Player player,
  VideoController? controller,
  PlayerProbe? probe,
});

/// Dependensi pemutar yang dipakai bersama halaman putar dan feed "Nonton Drama".
///
/// Lingkungan produksi memakai [live]: pemutar media_kit nyata dan system clock. Widget test tidak punya
/// Native library milik media_kit, inject `PlatformPlayer` palsu lewat [platformPlayerFactory],
/// membuat rantai nyata mulai stream / hentikan / selesai bisa berjalan di test.
@immutable
class PlayerEnvironment {
  const PlayerEnvironment({
    this.now = DateTime.now,
    this.platformPlayerFactory,
    this.diagnostics,
  });

  static const PlayerEnvironment live = PlayerEnvironment();

  /// ID pemutar yang dibuat dalam proses ini, dimulai dari 1, untuk menghubungkan event pemutar yang sama.
  static int _playerNumbers = 0;

  /// Jam dinding: waktu tutup otomatis dihitung dari sini, snapshot diagnostik juga dibatasi lewatnya.
  final DateTime Function() now;

  /// Ganti implementasi pemutar asli media_kit; saat null, buat pemutar asli.
  final PlatformPlayer Function()? platformPlayerFactory;

  /// Diagnostik log: tes injeksi instance dengan direktori sementara.
  final DiagnosticLog? diagnostics;

  /// Layanan diagnostik yang sebenarnya digunakan.
  ///
  /// Injeksi eksplisit diprioritaskan; saat tidak diinjeksi, hanya memberikan pemutar asli (produksi) kembali ke singleton global——
  /// widget test injects a fake player, by default doesn't generate diagnostic events, so at test end it won't
  /// Biarkan timer penyimpanan yang belum selesai.
  DiagnosticLog? get diagnosticSink =>
      diagnostics ??
      (platformPlayerFactory == null ? DiagnosticLog.instance : null);

  /// Buat pemutar dan output videonya.
  ///
  /// Implementasi yang disisipkan tidak memiliki output video native, tidak membuat [VideoController] (bergantung pada pemutar native
  /// Urutan inisialisasi), posisi layar menampilkan sampul.
  ///
  /// [entry] / [role] hanya untuk diagnostik: dua pemutar (pemutar utama dan episode berikutnya
  /// (Pra-muat) membedakan mereka satu sama lain.
  PlayerBundle createPlayer(
    VideoControllerConfiguration configuration, {
    PlayerEntry entry = PlayerEntry.playerScreen,
    PlayerRole role = PlayerRole.main,
    VideoOutputMode? outputMode,
  }) {
    final PlatformPlayer? platform = platformPlayerFactory?.call();
    if (platform != null) {
      final Player player = Player(platformPlayer: platform);
      return (
        player: player,
        controller: null,
        probe: _attachProbe(player, entry, role, false, outputMode),
      );
    }
    final Player player = Player();
    try {
      final VideoController controller = VideoController(
        player,
        configuration: configuration,
      );
      return (
        player: player,
        controller: controller,
        probe: _attachProbe(player, entry, role, true, outputMode),
      );
    } catch (_) {
      // Jika gagal membuat output video, lepaskan pemutar baru yang baru dibuat: setelah pengecualian dilempar, pihak pemanggil tidak bisa mendapatkannya,
      // Jika tidak dibersihkan akan bocor satu pemutar native (sesuai fallback di dua tempat pemanggil sebelum ekstraksi).
      try {
        unawaited(player.dispose());
      } catch (_) {}
      rethrow;
    }
  }

  PlayerProbe? _attachProbe(
    Player player,
    PlayerEntry entry,
    PlayerRole role,
    bool hasVideoOutput,
    VideoOutputMode? outputMode,
  ) {
    final DiagnosticLog? log = diagnosticSink;
    if (log == null) {
      return null;
    }
    final int number = ++_playerNumbers;
    log.record('player_created', <String, Object>{
      'player': number,
      'entry': entry,
      'role': role,
      'video_output': hasVideoOutput,
      'output_mode': outputMode ?? defaultVideoOutputMode(),
    });
    return PlayerProbe._(
      player,
      log: log,
      now: now,
      number: number,
      entry: entry,
      role: role,
    )..listen();
  }
}
