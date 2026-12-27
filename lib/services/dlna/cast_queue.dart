import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'cast_media.dart';
import 'cast_proxy.dart';
import 'dlna_device.dart';
import 'cenc/mp4_boxes.dart';
import 'dlna_control.dart';

/// Progres pemutaran yang dilaporkan sisi casting, ditulis host ke riwayat tontonan.
@immutable
class CastProgress {
  const CastProgress({
    required this.episode,
    required this.position,
    required this.duration,
    required this.completed,
  });

  final int episode;
  final Duration position;
  final Duration duration;

  /// Episode ini selesai diputar di TV.
  final bool completed;
}

/// Yang disediakan host (halaman putar) kepada sesi screen casting: cara mengambil satu episode, namanya, progres ditulis ke mana.
class CastQueue {
  const CastQueue({
    required this.episodeCount,
    required this.load,
    required this.title,
    required this.onProgress,
    this.autoAdvance = true,
  });

  final int episodeCount;
  final bool autoAdvance;

  /// Parse episode N; return null means this episode cannot be played (no stream available for TV).
  ///
  /// [fresh] saat true, harus mengambil alamat ulang dari server (retry setelah alamat kedaluwarsa),
  /// Tidak dapat menggunakan hasil cache sebelumnya.
  final Future<CastMedia?> Function(int episode, {bool fresh}) load;
  final String Function(int episode) title;
  final void Function(CastProgress progress) onProgress;
}

String describeCastError(Object error) => switch (error) {
  StateError() => error.message,
  DlnaException() => error.message,
  CastUpstreamException() => error.message,
  Mp4StructureError() => 'Enkripsi video ini belum didukung untuk cast(${error.message})',
  SocketException() => 'Tidak bisa menyambung ke server video atau TV, periksa jaringan',
  TimeoutException() => 'Koneksi habis waktu, pastikan perangkat di Wi-Fi yang sama',
  _ => 'Cast gagal, pastikan perangkat dan TV berada di Wi-Fi yang sama',
};

/// Implementasi sisi kontrol default: mengirim SOAP ke perangkat.
CastTransport defaultCastTransport(DlnaDevice device) =>
    DlnaControl(avTransportUrl: device.avTransportUrl);
