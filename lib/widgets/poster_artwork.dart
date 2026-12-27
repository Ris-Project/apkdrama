import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter/material.dart';

import '../models/drama.dart';
import '../services/cover_cache.dart';
import '../services/heic_fallback.dart';
import 'gradient_artwork.dart';

enum PosterVariant { card, thumb, full }

/// Sampul drama: prioritas gambar sampul asli ([Drama.coverUrl]), saat memuat/gagal/
/// Tanpa sampul fallback ke placeholder generatif gradasi tiga warna, jadi dalam kondisi apa pun layar tidak kosong.
class PosterArtwork extends StatelessWidget {
  const PosterArtwork({
    super.key,
    required this.drama,
    this.variant = PosterVariant.card,
  });

  final Drama drama;
  final PosterVariant variant;

  @override
  Widget build(BuildContext context) {
    final double scrim = switch (variant) {
      PosterVariant.card => 0.30,
      PosterVariant.thumb => 0.50,
      PosterVariant.full => 0.58,
    };
    final bool hasCover = drama.coverUrl.isNotEmpty;

    return Stack(
      fit: StackFit.expand,
      children: <Widget>[
        // Gradient fallback selalu di paling bawah: terlihat natural saat loading gambar dan saat error.
        GradientArtwork(
          colors: drama.coverColors,
          glyph: drama.title,
          scrim: scrim,
          wordmarkOpacity: variant == PosterVariant.full ? 0.06 : 0.10,
          wordmarkScale: variant == PosterVariant.full ? 0.50 : 0.64,
        ),
        if (hasCover)
          LayoutBuilder(
            builder: (BuildContext context, BoxConstraints constraints) {
              // Decode berdasarkan lebar layout, tetapi konvergen ke level 256 piksel (pembulatan ke atas): sumber gambar umum
              // Lebar 750~1080, sedangkan kartu desktop hanya memiliki beberapa ratus piksel logis, decoding ukuran penuh sia-sia
              // Waktu thread memori dan UI. Konvergensi level agar ImageCache key tidak berubah dengan layout
              // Getaran kecil (rotasi/scroll/perubahan status bar) bergerak – saat beralih antara mode potret dan lanskap masing-masing mengenai
              // Hindari decoding ulang seluruh halaman cover HEIC yang menyebabkan frame drop.
              final double width = constraints.maxWidth;
              final int? cacheWidth = width.isFinite && width > 0
                  ? ((width * MediaQuery.devicePixelRatioOf(context)) / 256)
                      .ceil() *
                      256
                  : null;
              return _CoverImage(drama: drama, cacheWidth: cacheWidth);
            },
          ),
        // Cover asli ditutupi layer mask gelap, pastikan badge/judul bisa dibaca (sama dengan scrim placeholder gradient).
        if (hasCover)
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: <Color>[
                  Colors.black.withValues(alpha: scrim * 0.6),
                  Colors.transparent,
                  Colors.black.withValues(alpha: scrim),
                ],
                stops: const <double>[0, 0.45, 1],
              ),
            ),
          ),
        if (variant == PosterVariant.thumb) const Center(child: _PlayGlyph()),
      ],
    );
  }
}

/// Gambar sampul yang diambil dari cache disk; sebelum diambil maupun saat dekode gagal, gradasi placeholder di bawahnya terlihat.
/// Selama menunggu unduh ulang karena kedaluwarsa, tampilkan gambar lama dulu, gambar baru tiba langsung menggantikan di tempat.
class _CoverImage extends StatefulWidget {
  const _CoverImage({required this.drama, this.cacheWidth});

  final Drama drama;
  final int? cacheWidth;

  @override
  State<_CoverImage> createState() => _CoverImageState();
}

class _CoverImageState extends State<_CoverImage> {
  StreamSubscription<File>? _subscription;
  File? _file;
  ui.Image? _fallbackImage;
  bool _fallbackStarted = false;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    _listen();
  }

  @override
  void didUpdateWidget(_CoverImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Saat menggunakan komponen di posisi yang sama di daftar untuk drama yang berbeda, gambar harus diambil ulang.
    if (oldWidget.drama.id != widget.drama.id ||
        oldWidget.drama.coverUrl != widget.drama.coverUrl) {
      // Gambar dan status lama dari drama baru tidak boleh diwarisi dari sebelumnya, pertama-tama kumpulkan.
      _subscription?.cancel();
      _resetFallback();
      _file = null;
      _listen();
    }
  }

  @override
  void dispose() {
    _generation++;
    _subscription?.cancel();
    _fallbackImage?.dispose();
    _fallbackImage = null;
    super.dispose();
  }

  void _resetFallback() {
    _generation++;
    _fallbackStarted = false;
    _fallbackImage?.dispose();
    _fallbackImage = null;
  }

  /// Saat kedaluwarsa, tampilkan gambar lama dulu, ganti dengan yang baru setelah tiba; jika langganan gagal, proses berhenti di sini,
  /// Sampul yang sudah ditampilkan dipertahankan di tempatnya.
  void _listen() {
    _subscription = CoverCache.instance.load(widget.drama).listen((File file) {
      if (mounted) {
        setState(() {
          _resetFallback();
          _file = file;
        });
      }
    }, onError: (Object error) {});
  }

  /// Fallback sekali setelah dekode gagal: hanya dipanggil untuk Windows/Linux dan file benar-benar HEIC.
  /// Dekoding dalam paket.
  Future<void> _scheduleFallback(File file) async {
    if (_fallbackStarted || !mounted) {
      return;
    }
    _fallbackStarted = true;
    final int gen = _generation;
    if (!isHeicFallbackPlatform()) {
      return;
    }
    if (!await fileLooksLikeHeic(file.path)) {
      // Dekoding asli gagal tetapi file bukan HEIC (rusak / bukan format): pertahankan placeholder gradien.
      // Baris ini membantu membedakan 'fallback tidak dijalankan' dan 'fallback decoding gagal' saat debugging.
      if (kDebugMode) {
        debugPrint('[heic-fallback] header file bukan HEIC, lewati dekode paket: '
            '${file.path}');
      }
      return;
    }
    if (!mounted || gen != _generation) {
      return;
    }
    await _decodeViaLibheif(file, gen);
  }

  /// Ganti libheif di dalam paket untuk dekode dan ubah menjadi [ui.Image]; hasilnya masuk ke [_fallbackImage].
  Future<void> _decodeViaLibheif(File file, int gen) async {
    try {
      final HeicDecodeResult result = await decodeHeicFile(file.path);
      if (!mounted || gen != _generation) {
        return;
      }
      ui.decodeImageFromPixels(
        result.rgba,
        result.width,
        result.height,
        ui.PixelFormat.rgba8888,
        (ui.Image image) {
          if (!mounted || gen != _generation) {
            image.dispose();
            return;
          }
          debugPrint(
            '[heic-fallback] kena dekode libheif dalam paket '
            '(fallback setelah dekode gagal) ${result.width}x${result.height}',
          );
          setState(() {
            _fallbackImage?.dispose();
            _fallbackImage = image;
          });
        },
      );
    } catch (error) {
      debugPrint('[heic-fallback] dekode paket gagal: $error');
      // Gagal dipertahankan: tampilkan placeholder gradien latar belakang, sesuai perilaku asli.
    }
  }

  @override
  Widget build(BuildContext context) {
    final ui.Image? fallback = _fallbackImage;
    if (fallback != null) {
      return RawImage(
        image: fallback,
        fit: BoxFit.cover,
        alignment: Alignment.topCenter,
      );
    }
    final File? file = _file;
    if (file == null) {
      return const SizedBox.shrink();
    }
    return Image.file(
      file,
      cacheWidth: widget.cacheWidth,
      fit: BoxFit.cover,
      alignment: Alignment.topCenter,
      // CDN signature URL tidak valid, jaringan terputus tanpa cache, direktori cache tidak tersedia: kembali ke placeholder gradien tanpa pemberitahuan.
      // On Windows/Linux when original decode fails and file is confirmed HEIC, use bundled libheif instead.
      errorBuilder: (_, _, _) {
        _scheduleFallback(file);
        return const SizedBox.shrink();
      },
      // Tampilkan gradien latar belakang sebelum loading selesai untuk menghindari flash putih.
      frameBuilder:
          (BuildContext context, Widget child, int? frame, bool wasLoaded) {
            if (wasLoaded || frame != null) {
              return child;
            }
            return const SizedBox.shrink();
          },
    );
  }
}

class _PlayGlyph extends StatelessWidget {
  const _PlayGlyph();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 32,
      height: 32,
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.28),
        shape: BoxShape.circle,
        border: Border.all(
          color: Colors.white.withValues(alpha: 0.38),
          width: 0.8,
        ),
      ),
      child: const Icon(
        Icons.play_arrow_rounded,
        size: 18,
        color: Colors.white,
      ),
    );
  }
}
