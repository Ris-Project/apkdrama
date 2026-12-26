import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'cast_media.dart';
import 'cast_proxy.dart';
import 'dlna_device.dart';
import 'cenc/mp4_boxes.dart';
import 'dlna_control.dart';

/// 投屏侧上报的播放进度，由宿主写进观看历史。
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

  /// 本集在电视上播完了。
  final bool completed;
}

/// 宿主（播放页）提供给投屏会话的东西：怎么取某一集、叫什么、进度写哪。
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

  /// 解析第 N 集；返回 null 表示这一集投不了（没有电视能播的流）。
  ///
  /// [fresh] 为 true 时必须重新向服务端取址（地址已过期后的重试），
  /// 不能复用之前缓存的结果。
  final Future<CastMedia?> Function(int episode, {bool fresh}) load;
  final String Function(int episode) title;
  final void Function(CastProgress progress) onProgress;
}

String describeCastError(Object error) => switch (error) {
  StateError() => error.message,
  DlnaException() => error.message,
  CastUpstreamException() => error.message,
  Mp4StructureError() => 'Enkripsi video ini belum didukung untuk cast（${error.message}）',
  SocketException() => 'Tidak bisa menyambung ke server video atau TV, periksa jaringan',
  TimeoutException() => 'Koneksi habis waktu, pastikan perangkat di Wi-Fi yang sama',
  _ => 'Cast gagal, pastikan perangkat dan TV berada di Wi-Fi yang sama',
};

/// 默认的控制端实现：对设备发 SOAP。
CastTransport defaultCastTransport(DlnaDevice device) =>
    DlnaControl(avTransportUrl: device.avTransportUrl);
