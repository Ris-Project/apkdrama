import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../app_state/tv_prefs.dart';
import '../theme/app_colors.dart';

/// Layer indikator fokus global.
///
/// UI ini dibuat untuk layar sentuh: [InkWell] memang bisa difokuskan tombol arah / remote, tapi fokusnya
/// Highlight digambar di layer ink milik Material, akan tertutup gambar sampul opaque dan latar gradasi, karena itu
/// di UI tidak terlihat "Lokasi fokus saat ini".
///
/// Alih-alih membungkus setiap komponen fokusable dengan outline satu per satu (satu terlewat berarti satu tempat kurang), di sini pada
/// Digambar seragam di atas [Navigator]: mendengarkan perubahan fokus [FocusManager], ambil fokus saat ini
/// RenderBox rect node, di atasnya digambar satu lingkaran outline warna brand. Semua route, semua komponen tercakup sekali jalan.
///
/// Menggambar atau tidak ditentukan toggle "mode remote TV" ([tvControlModeNotifier]): desktop
/// Keyboard-mouse punya hover dan kursor, default tidak digambar; TV / setelah diaktifkan manual baru dibutuhkan (issue #88).
class FocusRingOverlay extends StatefulWidget {
  const FocusRingOverlay({
    super.key,
    required this.child,
    this.tvControlEnabled,
  });

  final Widget child;

  /// Sumber sakelip penutup (untuk injeksi uji); jika tidak diisi, akan dibaca dari [tvControlModeNotifier] global.
  final ValueListenable<bool>? tvControlEnabled;

  @override
  State<FocusRingOverlay> createState() => _FocusRingOverlayState();
}

class _FocusRingOverlayState extends State<FocusRingOverlay> {
  /// Persegi fokus saat ini (koordinat global). Kosong berarti tidak ditampilkan.
  final ValueNotifier<Rect?> _rect = ValueNotifier<Rect?>(null);

  /// Frame callback sudah di-queue: notifikasi scroll bisa datang berkali-kali per frame, hanya dihitung sekali.
  bool _syncScheduled = false;

  ValueListenable<bool> get _tvControlEnabled =>
      widget.tvControlEnabled ?? tvControlModeNotifier;

  @override
  void initState() {
    super.initState();
    FocusManager.instance.addListener(_sync);
    // Switch antara layar sentuh dan keyboard/mouse juga harus di-recompute: layar sentuh tidak menggambar border.
    FocusManager.instance.addHighlightModeListener(_onHighlightModeChanged);
    // perubahan toggle harus langsung berlaku, tidak perlu menunggu perubahan fokus berikutnya.
    _tvControlEnabled.addListener(_sync);
  }

  @override
  void dispose() {
    FocusManager.instance.removeListener(_sync);
    FocusManager.instance.removeHighlightModeListener(_onHighlightModeChanged);
    _tvControlEnabled.removeListener(_sync);
    _rect.dispose();
    super.dispose();
  }

  void _onHighlightModeChanged(FocusHighlightMode mode) => _sync();

  /// Saat digulir, node fokus tidak berubah tetapi posisinya berubah: koordinat lama akan tetap di posisi semula.
  ///
  /// Notifikasi pengguliran hanya mengantri satu kali pemeriksaan koordinat; ketika outline terlihat, pantau frame yang dirender sebenarnya,
  /// tetapi tidak secara aktif meminta frame atau mengaktifkan ticker, tidak akan refresh tambahan saat idle.
  bool _onScrollNotification(ScrollNotification notification) {
    _scheduleSync();
    return false;
  }

  void _scheduleSync() {
    if (_syncScheduled) {
      return;
    }
    _syncScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _syncScheduled = false;
      if (!mounted) {
        return;
      }
      _sync();
    });
  }

  /// Apakah kontrol fokus adalah input teks: ia akan menggambar kursor sendiri, tidak peri border tambahan.
  ///
  /// Hanya melihat `ctx.widget` tidak cukup——node fokus input terpasang di dalam EditableText
  /// Fokus ada di atas, jadi harus lihat ancestor.
  bool _isTextInput(BuildContext ctx) {
    if (ctx.widget is EditableText) {
      return true;
    }
    bool inside = false;
    ctx.visitAncestorElements((Element element) {
      if (element.widget is EditableText) {
        inside = true;
        return false;
      }
      return true;
    });
    return inside;
  }

  void _sync() {
    final FocusNode? node = FocusManager.instance.primaryFocus;
    Rect? next;

    // Triple gating: switch aktif + interaksi keyboard/mouse/remote (layar sentuh tidak digambar) + input bukan teks.
    final bool showRing =
        _tvControlEnabled.value &&
        FocusManager.instance.highlightMode == FocusHighlightMode.traditional;

    final BuildContext? ctx = node?.context;
    if (ctx != null && showRing && !_isTextInput(ctx)) {
      final RenderObject? ro = ctx.findRenderObject();
      if (ro is RenderBox && ro.attached && ro.hasSize && ro.size.isFinite) {
        final Offset topLeft = ro.localToGlobal(Offset.zero);
        final Rect rect = topLeft & ro.size;
        // Fokus ukuran layar penuh (misal container yang memenuhi) hanya akan menggambar kotak tepi, malah mengganggu.
        final Size screen = MediaQueryData.fromView(
          WidgetsBinding.instance.platformDispatcher.views.first,
        ).size;
        final bool looksLikeFullScreen =
            rect.width >= screen.width - 2 && rect.height >= screen.height - 2;
        if (!looksLikeFullScreen) {
          next = rect;
        }
      }
    }

    if (next != _rect.value) {
      _rect.value = next;
    }
    if (next != null) {
      // Hanya amati bingkai render berikutnya yang sebenarnya, jangan minta bingkai baru. Dengan cara ini, resize jendela, animasi routing,
      // Transform non-scroll displacements also follow; ticker doesn't start continuous refresh when idle.
      // Setelah outline disembunyikan atau dihancurkan, berhenti berlangganan; tidak membangun ulang jika koordinat tidak berubah.
      _scheduleSync();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: <Widget>[
        NotificationListener<ScrollNotification>(
          onNotification: _onScrollNotification,
          child: widget.child,
        ),
        Positioned.fill(
          child: IgnorePointer(
            child: ValueListenableBuilder<Rect?>(
              valueListenable: _rect,
              builder: (BuildContext context, Rect? rect, _) {
                if (rect == null) {
                  return const SizedBox.shrink();
                }
                return CustomPaint(
                  painter: _FocusRingPainter(
                    rect: rect,
                    color: context.colors.brand,
                  ),
                );
              },
            ),
          ),
        ),
      ],
    );
  }
}

class _FocusRingPainter extends CustomPainter {
  _FocusRingPainter({required this.rect, required this.color});

  final Rect rect;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    // Batang pendek dengan rasio aspek ekstrem (misalnya item kapsul di sidebar desktop) digambar berdasarkan radius kapsul,
    // Kalau tidak, persegi panjang dengan sudut melengkung kecil yang tetap akan bertentangan dengan bentuk kapsul item itu sendiri.
    final bool pillLike = rect.height > 0 && rect.width >= rect.height * 3;
    final double radius = pillLike ? rect.height / 2 : 10;
    final RRect rr = RRect.fromRectAndRadius(
      rect.inflate(2),
      Radius.circular(radius),
    );
    // Gambar dulu lingkaran warna gelap sebagai latar belakang, agar judul terlihat jelas bahkan di cover berwarna terang.
    canvas.drawRRect(
      rr,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 4
        ..color = Colors.black.withValues(alpha: 0.45),
    );
    canvas.drawRRect(
      rr,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..color = color,
    );
  }

  @override
  bool shouldRepaint(_FocusRingPainter old) =>
      old.rect != rect || old.color != color;
}
