import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../app_state/danmaku_prefs.dart';
import '../models/danmaku_cue.dart';

part 'danmaku_layer_painter.dart';

/// Layer danmaku: berdasarkan posisi pemutaran mendorong danmaku dari kanan ke kiri, atau tampil tetap di atas/bawah.
///
/// Posisi berasal dari [position] (stream posisi pemutar), di antara dua pembaruan posisi dilengkapi linear dengan Ticker
/// interupsi — position media_kit baru didorong sekitar tiap ratusan milidetik, menggambar langsung menurut itu akan tersentak-sentak.
/// Saat [playing] false berhenti memajukan, memastikan setelah pause danmaku dan progres video berhenti bersama.
/// Hanya bertugas menggambar, toggle dan pemuatan data dikendalikan pemanggil.
class DanmakuLayer extends StatefulWidget {
  const DanmakuLayer({
    super.key,
    required this.cues,
    required this.position,
    required this.playing,
    this.travel = const Duration(seconds: 8),
    this.fontSize = 15,
    this.area = DanmakuArea.scroll,
    this.rate = 1.0,
  });

  /// Seluruh danmaku episode, diurut kasar berdasarkan waktu muncul (urutan tidak mempengaruhi rendering, hanya penampilan aloksi trek).
  final List<DanmakuCue> cues;

  /// Pemutar kemajuan saat ini.
  final ValueListenable<Duration> position;

  /// Apakah sedang diputar; saat jeda, danmaku berhenti, setelah dipulihkan lanjutkan sinkronisasi.
  final ValueListenable<bool> playing;

  /// Waktu yang dibutuhkan untuk satu barisan danmaku bergerak dari tepi kanan ke luar tepi kiri; durasi tinggal danmaku atas/bawah juga menggunakan ini.
  final Duration travel;

  final double fontSize;

  /// Posisi tampilan: scroll / atas / bawah.
  final DanmakuArea area;

  /// Kecepatan putar saat ini: interpolasi berdasarkan kecepatan putar untuk menghindari komentar berjalan tertinggal dari progress bar pada kecepatan tinggi.
  final double rate;

  @override
  State<DanmakuLayer> createState() => _DanmakuLayerState();
}

/// Menghitung rect yang harus ditempati layer danmaku: adaptasi contain menurut lebar-tinggi video dan rata tengah.
///
/// Ponsel potret atas-bawah ada letterbox, danmaku hanya digambar dalam area gambar, menghindari jatuh ke status bar, title bar atau
/// di control bar; saat ukuran video tidak diketahui fallback ke seluruh area tersedia.
Rect danmakuVideoRect({
  required Size area,
  required int videoWidth,
  required int videoHeight,
}) {
  if (videoWidth <= 0 || videoHeight <= 0) {
    return Offset.zero & area;
  }
  final double scale = math.min(
    area.width / videoWidth,
    area.height / videoHeight,
  );
  return Rect.fromCenter(
    center: Offset(area.width / 2, area.height / 2),
    width: videoWidth * scale,
    height: videoHeight * scale,
  );
}

/// Menghitung jam danmaku untuk satu frame.
///
/// Saat pause berhenti di posisi pemutaran nyata terakhir [base], tidak lagi ekstrapolasi menurut waktu berlalu — ini
/// Titik perbaikan akar "setelah pause danmaku masih berjalan".
@visibleForTesting
Duration danmakuClockAt({
  required Duration base,
  required Duration baseAtTick,
  required Duration tickNow,
  required bool playing,
  double rate = 1.0,
}) {
  if (!playing) {
    return base;
  }
  final int elapsedUs = (tickNow - baseAtTick).inMicroseconds;
  final int posUs = (elapsedUs * rate).round();
  final Duration pos = base + Duration(microseconds: posUs);
  return pos.isNegative ? Duration.zero : pos;
}

/// Deviasi setelah pembaruan posisi dilengkapi linear dalam [window]: 0 berarti baru mulai, 1 berarti sudah menyusul.
@visibleForTesting
double danmakuCorrectionProgress({
  required Duration startedAt,
  required Duration now,
  required Duration window,
}) {
  if (window <= Duration.zero) {
    return 1;
  }
  final int elapsedUs = (now - startedAt).inMicroseconds;
  if (elapsedUs <= 0) {
    return 0;
  }
  return (elapsedUs / window.inMicroseconds).clamp(0.0, 1.0);
}

class _DanmakuLayerState extends State<DanmakuLayer>
    with SingleTickerProviderStateMixin {
  late final Ticker _ticker = createTicker(_onTick);

  /// Posisi pemutaran setelah interpolasi, memicu redraw.
  final ValueNotifier<Duration> _clock = ValueNotifier<Duration>(Duration.zero);

  /// Posisi terakhir dari pemutar, dan waktu ticker saat itu.
  Duration _base = Duration.zero;
  Duration _baseAtTick = Duration.zero;
  Duration _tickNow = Duration.zero;

  /// deviasi kecil antara update posisi dan clock tween, diperbaiki secara linier dalam [_correctionWindow],
  /// Hindari peristiwa posisi setiap 500ms yang membuat komentar berjalan (danmaku) melompat kembali ke posisi pemutar.
  Duration _correction = Duration.zero;
  Duration _correctionStartedAtTick = Duration.zero;

  /// Jika deviasi melebihi nilai ini, dianggap pengguna melompat progress, langsungs sejajarkan.
  static const Duration _hardSeekThreshold = Duration(seconds: 1);
  static const Duration _correctionWindow = Duration(milliseconds: 300);

  @visibleForTesting
  Duration get clockForTest => _clock.value;

  List<_CueLayout> _layouts = const <_CueLayout>[];
  List<DanmakuCue>? _preparedCues;
  Size? _preparedSize;
  DanmakuArea? _preparedArea;
  double? _preparedFontSize;
  Duration? _preparedTravel;

  /// Jarak horizontal minimum antara dua pesan `danmaku` yang menggulir di jalur yang sama (dalam piksel).
  static const double _laneGapPx = 24;

  /// Area yang digunakan oleh danmaku (komentar berjalan) hanya memenuhi proporsi bagian atas/bawah video, tidak mengisi seluruh layar.
  static const double _laneBandFraction = 0.35;

  /// Maksimal beberapa trek di satu sisi.
  static const int _maxLanes = 5;

  @visibleForTesting
  int get layoutCountForTest => _layouts.length;

  @visibleForTesting
  List<double> get layoutTopsForTest =>
      _layouts.map((_CueLayout layout) => layout.top).toList();

  @visibleForTesting
  List<double> get layoutWidthsForTest =>
      _layouts.map((_CueLayout layout) => layout.width).toList();

  @override
  void initState() {
    super.initState();
    widget.position.addListener(_onPosition);
    widget.playing.addListener(_onPlayingChanged);
    _base = widget.position.value;
    _ticker.start();
  }

  @override
  void didUpdateWidget(covariant DanmakuLayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.position != widget.position) {
      oldWidget.position.removeListener(_onPosition);
      widget.position.addListener(_onPosition);
      _base = widget.position.value;
      _correction = Duration.zero;
    }
    if (oldWidget.playing != widget.playing) {
      oldWidget.playing.removeListener(_onPlayingChanged);
      widget.playing.addListener(_onPlayingChanged);
      _onPlayingChanged();
    }
    if (oldWidget.rate != widget.rate) {
      // Saat ganti kecepatan mulai ulang dari posisi aktual, hindari perbedaan waktu karena kecepatan lama.
      _base = widget.position.value;
      _baseAtTick = _tickNow;
      _correction = Duration.zero;
    }
  }

  @override
  void dispose() {
    widget.position.removeListener(_onPosition);
    widget.playing.removeListener(_onPlayingChanged);
    _ticker.dispose();
    _clock.dispose();
    super.dispose();
  }

  void _onPosition() {
    final Duration target = widget.position.value;
    final Duration current = _clock.value;
    final Duration drift = target - current;

    // Jeda atau user loncat progress: langsung sejajarkan, danmaku harus langsung ke posisi baru.
    if (!widget.playing.value || drift.abs() > _hardSeekThreshold) {
      _base = target;
      _baseAtTick = _tickNow;
      _correction = Duration.zero;
      _clock.value = target;
      return;
    }

    // Deviasi kecil saat pemutaran normal: pertahankan posisi tween saat ini, distribusi kesalahan ke
    // Dalam 300ms, hindari teleportasi pada setiap pembaruan posisi (sekitar 500ms).
    _base = current;
    _baseAtTick = _tickNow;
    _correction = drift;
    _correctionStartedAtTick = _tickNow;
  }

  /// Saakn beralih antara putar/jeda, atur titik acuan tween ke posisi aktual untuk menghindari loncatan saat pemutaran dilanjutkan.
  void _onPlayingChanged() {
    _base = widget.position.value;
    _baseAtTick = _tickNow;
    _correction = Duration.zero;
    if (!widget.playing.value) {
      _clock.value = _base;
    }
  }

  void _onTick(Duration elapsed) {
    _tickNow = elapsed;
    // Saat jeda tidak di-advance: position stream tidak lagi di-push, kalau lanjut pakai ekstrapolasi berdasarkan waktu berlalu,
    // Danmaku akan terus bergulir terlepas dari progress bar video. Membeku di posisi terakhir yang valid.
    if (!widget.playing.value) {
      _baseAtTick = elapsed;
      _clock.value = _base;
      return;
    }
    final Duration pos = danmakuClockAt(
      base: _base,
      baseAtTick: _baseAtTick,
      tickNow: elapsed,
      playing: widget.playing.value,
      rate: widget.rate,
    );
    _clock.value = _applyCorrection(pos, elapsed);
  }

  /// Asumsikan perbedaan pembaruan posisi dalam [_correctionWindow]; setelah selesai,
  /// Kesalahan dimasukkan ke dalam acuan untuk menghindari frame berikutnya melompat kembali.
  Duration _applyCorrection(Duration pos, Duration tickNow) {
    final Duration correction = _correction;
    if (correction == Duration.zero) {
      return pos;
    }
    final double progress = danmakuCorrectionProgress(
      startedAt: _correctionStartedAtTick,
      now: tickNow,
      window: _correctionWindow,
    );
    if (progress >= 1) {
      _base += correction;
      _baseAtTick = tickNow;
      _correction = Duration.zero;
      final Duration corrected = pos + correction;
      return corrected.isNegative ? Duration.zero : corrected;
    }
    final Duration corrected = pos + correction * progress;
    return corrected.isNegative ? Duration.zero : corrected;
  }

  @override
  Widget build(BuildContext context) {
    if (widget.cues.isEmpty) {
      return const SizedBox.shrink();
    }
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        final Size size = Size(constraints.maxWidth, constraints.maxHeight);
        _ensurePrepared(size);
        return IgnorePointer(
          child: RepaintBoundary(
            child: CustomPaint(
              size: size,
              painter: _DanmakuPainter(
                layouts: _layouts,
                clock: _clock,
                travel: widget.travel,
                fontSize: widget.fontSize,
                area: widget.area,
              ),
            ),
          ),
        );
      },
    );
  }

  /// Ukuran teks prasusun dan trek; dihitung ulang hanya saat ukuran, data, atau parameter rendering berubah.
  void _ensurePrepared(Size size) {
    if (_preparedSize == size &&
        identical(_preparedCues, widget.cues) &&
        _preparedArea == widget.area &&
        _preparedFontSize == widget.fontSize &&
        _preparedTravel == widget.travel) {
      return;
    }
    _preparedSize = size;
    _preparedCues = widget.cues;
    _preparedArea = widget.area;
    _preparedFontSize = widget.fontSize;
    _preparedTravel = widget.travel;

    final bool fixed = widget.area != DanmakuArea.scroll;
    final int travelMs = widget.travel.inMilliseconds;
    final double lineHeight = widget.fontSize * 1.15 + 8;
    final double bandHeight = size.height * _laneBandFraction;
    final int lanes = math.max(
      1,
      math.min(_maxLanes, (bandHeight / lineHeight).floor()),
    );
    final List<_Lane> laneStates = List<_Lane>.generate(lanes, (_) => _Lane());
    final List<_CueLayout> out = <_CueLayout>[];
    final List<DanmakuCue> cues = List<DanmakuCue>.of(widget.cues)
      ..sort((DanmakuCue a, DanmakuCue b) => a.offsetMs.compareTo(b.offsetMs));

    for (final DanmakuCue cue in cues) {
      final TextPainter painter = TextPainter(
        text: TextSpan(
          text: cue.text,
          style: TextStyle(
            fontSize: widget.fontSize,
            height: 1.15,
            fontWeight: FontWeight.w600,
            color: Colors.white,
            shadows: const <Shadow>[
              Shadow(color: Color(0xCC000000), blurRadius: 3),
            ],
          ),
        ),
        maxLines: 1,
        ellipsis: '…',
        textDirection: TextDirection.ltr,
      )..layout(maxWidth: size.width * 0.75);
      if (painter.width <= 0) {
        painter.dispose();
        continue;
      }

      // Cari satu track yang benar-benar bisa diputar; kalau penuh, buang track ini, jangan paksa teks bertumpuk.
      int lane = -1;
      for (int i = 0; i < lanes; i++) {
        final _Lane state = laneStates[i];
        if (!state.occupied) {
          lane = i;
          break;
        }
        if (fixed) {
          // Danmaku statis mengisi seluruh durasi tampilan.
          if (cue.offsetMs - state.startMs >= travelMs) {
            lane = i;
            break;
          }
        } else {
          // Dihitung berdasarkan lebar teks dan kecepatan: ekor item sebelumnya harus minimal keluar dari margin kanan [_laneGapPx]
          // baru memperbolehkan entry berikutnya, hindari danmaku panjang bertabrakan di sisi kanan.
          final double clearMs =
              (state.width + _laneGapPx) *
              travelMs /
              (size.width + state.width);
          if (cue.offsetMs - state.startMs >= clearMs) {
            lane = i;
            break;
          }
        }
      }
      if (lane < 0) {
        painter.dispose();
        continue;
      }

      laneStates[lane]
        ..occupied = true
        ..startMs = cue.offsetMs
        ..width = painter.width;
      final double top = widget.area == DanmakuArea.bottom
          ? size.height - (lane + 1) * lineHeight - 2
          : lane * lineHeight + 2;
      out.add(_CueLayout(cue: cue, painter: painter, top: top));
    }
    for (final _CueLayout old in _layouts) {
      old.painter.dispose();
    }
    _layouts = out;
  }
}
