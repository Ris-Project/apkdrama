import 'package:flutter/material.dart';

/// Satu episode publik yang terdaftar (dari listEpisodes).
@immutable
class EpisodeInfo {
  const EpisodeInfo({
    required this.id,
    required this.seriesId,
    required this.number,
    required this.title,
    required this.playable,
  });

  final String id;
  final String seriesId;
  final int number;
  final String title;
  final bool playable;
}

/// Salah satu representasi stream dalam model pemutaran.
@immutable
class StreamInfo {
  const StreamInfo({
    required this.definition,
    required this.url,
    required this.backupUrl,
    this.codec = '',
    this.width = 0,
    this.height = 0,
    this.hls = false,
    this.dash = false,
    this.protected = false,
    this.encryption = '',
  });

  /// Label resolusi, seperti "720p".
  final String definition;
  final String url;
  final String backupUrl;
  final String codec;

  /// bytevc2 adalah encoding buatan ByteDance, mpv/ffmpeg tidak memiliki decoder, pasti menghasilkan layar hitam jika diaktifkan
  /// (Audio/danmaku normal), lihat issue #8.
  static bool isUndecodableCodec(String codec) => codec == 'bytevc2';

  /// Apakah stream tidak dapat didekode oleh pemutar (saat ini hanya bytevc2).
  bool get undecodable => isUndecodableCodec(codec);
  final int width;
  final int height;
  final bool hls;
  final bool dash;

  /// Tanda aliran terenkripsi; skema enkripsi lihat [encryption] (misal "cenc-aes-ctr").
  final bool protected;
  final String encryption;

  String get label {
    final StringBuffer sb = StringBuffer(definition.isEmpty ? 'Tidak diketahui' : definition);
    if (hls) {
      sb.write(' · HLS');
    } else if (dash) {
      sb.write(' · DASH');
    }
    if (protected) {
      sb.write(' · terenkripsi');
    }
    return sb.toString();
  }
}

/// Hasil satu resolve pemutaran: kandidat stream + kunci konten yang tersedia.
@immutable
class PlaybackBundle {
  const PlaybackBundle({
    required this.episodeId,
    required this.streams,
    this.contentKeyHex = '',
    this.expiresAt = 0,
    this.durationSeconds = 0,
  });

  final String episodeId;
  final List<StreamInfo> streams;

  /// 16 byte kunci AES dalam heksadesimal kecil; kosong jika tidak terenkripsi atau gagal parsing.
  final String contentKeyHex;

  /// Waktu kedaluwarsa URL stream (detik unix); 0 berarti tidak diketahui.
  final int expiresAt;
  final int durationSeconds;

  bool get hasKey => contentKeyHex.isNotEmpty;

  /// Apakah stream ini bisa langsung dimulai: ada alamat, dapat didekode, stream yang dienkripsi juga membutuhkan kunci yang sudah didapatkan.
  bool canPlay(StreamInfo stream) =>
      stream.url.isNotEmpty &&
      !stream.undecodable &&
      (!stream.protected || hasKey);

  /// apakah ada aliran yang dapat diputar; jika false, pemanggil harus menyatakan alasannya secara eksplisit alih-alih menampilkan layar hitam.
  bool get hasPlayableStream => streams.any(canPlay);

  /// Pemilihan stream: prioritas tidak dienkripsi, lalu pilih resolusi tertinggi; ketika [definition] diberikan, pilih hanya di tingkatan tersebut.
  StreamInfo? playableStream({String? definition}) {
    StreamInfo? best;
    for (final StreamInfo stream in streams) {
      if (!canPlay(stream) ||
          (definition != null && stream.definition != definition)) {
        continue;
      }
      if (best == null ||
          (best.protected && !stream.protected) ||
          (best.protected == stream.protected &&
              stream.height > best.height)) {
        best = stream;
      }
    }
    return best;
  }

  /// Aturan pemilihan stream yang sama dengan [preferred], tapi mengecualikan stream yang tidak bisa didekode;
  /// Kembalikan null jika tidak ada stream yang dapat didekode (pemanggil harus memberikan kesalahan yang jelas bukan layar hitam).
  StreamInfo? get decodablePreferred => playableStream();

  /// apakah semua stream tidak dapat didekode (pada kondisi ini harus memberi tahu pengguna alih-alih diam-diam menampilkan layar hitam).
  /// Posisi tanpa alamat tidak dihitung: mereka bukan kandidat di tempat pertama.
  bool get allUndecodable {
    final Iterable<StreamInfo> available =
        streams.where((StreamInfo s) => s.url.isNotEmpty);
    return available.isNotEmpty &&
        available.every((StreamInfo s) => s.undecodable);
  }

  /// Pemilihan stream default: pertama yang tidak dienkripsi, lalu yang memiliki resolusi tertinggi.
  StreamInfo? get preferred {
    if (streams.isEmpty) {
      return null;
    }
    final List<StreamInfo> clear =
        streams.where((StreamInfo s) => !s.protected && s.url.isNotEmpty).toList();
    final List<StreamInfo> pool = clear.isNotEmpty ? clear : streams;
    pool.sort((StreamInfo a, StreamInfo b) => b.height.compareTo(a.height));
    return pool.first;
  }
}
