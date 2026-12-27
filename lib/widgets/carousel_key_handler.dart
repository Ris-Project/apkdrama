import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// membuat carousel bisa diganti halaman kiri-kanan dengan tombol arah.
///
/// Hanya mengambil alih ←/→ saat memegang fokus sendiri: saat fokus ada di kartu dalam carousel, tombol akan bubble ke sini dulu,
/// Tanpa menilai `hasPrimaryFocus` akan menelan tombol kiri/kanan pada kartu dan membalik halaman — bagi pengguna tampak
/// "Tombol arah ditekan, halaman ikut bergeser"。
///
/// Dipisah jadi komponen publik agar bisa langsung memverifikasi penanganan keyboard ini di host test desktop:
/// Carousel beranda hanya dirender di mobile (`HomeScreen` menilai platform lewat Platform `dart:io`),
/// Di desktop / CI Linux dalam halaman penuh sama sekali tidak ada PageView.
class CarouselKeyHandler extends StatefulWidget {
  const CarouselKeyHandler({
    super.key,
    required this.controller,
    required this.count,
    required this.child,
  });

  final PageController controller;
  final int count;
  final Widget child;

  @override
  State<CarouselKeyHandler> createState() => _CarouselKeyHandlerState();
}

class _CarouselKeyHandlerState extends State<CarouselKeyHandler> {
  void _step(int direction) {
    final PageController c = widget.controller;
    if (!c.hasClients) {
      return;
    }
    final int from = c.page?.round() ?? 0;
    final int target = (from + direction).clamp(0, widget.count - 1);
    if (target == from) {
      return;
    }
    c.animateToPage(
      target,
      duration: const Duration(milliseconds: 320),
      curve: Curves.easeOutCubic,
    );
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) {
      return KeyEventResult.ignored;
    }
    // hanya mengambil alih saat memiliki fokus: ketika fokus ada di kartu dalam carousel, tombol akan bubble-up ke sini terlebih dahulu,
    // Tidak mengecek PrimaryFocus akan menyedot tombol kiri-kanan di kartu dan mengubah halaman.
    if (!node.hasPrimaryFocus) {
      return KeyEventResult.ignored;
    }
    if (event.logicalKey == LogicalKeyboardKey.arrowLeft) {
      _step(-1);
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.arrowRight) {
      _step(1);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    return Focus(onKeyEvent: _onKey, child: widget.child);
  }
}
