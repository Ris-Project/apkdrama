import 'dart:io' show Platform;
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../theme/app_colors.dart';

/// Horizontal page padding that keeps content centered and capped at 720dp on
/// tablets while staying at 16dp on phones.
/// Desktop (Windows / macOS / Linux) dilonggarkan ke 1200dp: di jendela lebar konten memenuhi layar (mengacu aplikasi drama pendek desktop
/// client), mobile (termasuk tablet) tetap mempertahankan batas atas 720dp seperti semula.
double horizontalPagePadding(BuildContext context) {
  final double width = MediaQuery.sizeOf(context).width;
  final double maxContentWidth =
      Platform.isWindows || Platform.isMacOS || Platform.isLinux
      ? 1200
      : AppTokens.maxContentWidth;
  if (width > maxContentWidth + AppTokens.pagePadding * 2) {
    return (width - maxContentWidth) / 2;
  }
  return AppTokens.pagePadding;
}

/// Margin horizontal halaman baca satu kolom seperti form, daftar setelan: di layar lebar dibatasi lebar konten maksimum (default 720dp)
/// dan di tengah, menghindari judul kiri dan toggle kanan terlalu berjauhan.
double horizontalFormPadding(
  BuildContext context, {
  double maxWidth = AppTokens.maxContentWidth,
}) {
  final double width = MediaQuery.sizeOf(context).width;
  if (width > maxWidth + AppTokens.pagePadding * 2) {
    return (width - maxWidth) / 2;
  }
  return AppTokens.pagePadding;
}

/// Page content width after [horizontalPagePadding], floored at zero so the
/// first frame (viewport metrics still empty) cannot yield negative grid
/// extents.
double pageContentWidth(BuildContext context) {
  return math.max(
    0,
    MediaQuery.sizeOf(context).width - horizontalPagePadding(context) * 2,
  );
}

/// Responsive column count for the poster grid.
/// Jendela lebar (desktop) dilonggarkan bertahap sampai 6 kolom, ukuran poster tetap mendekati kesan mobile.
int dramaGridColumns(double contentWidth) {
  if (contentWidth < 300) {
    return 2;
  }
  if (contentWidth >= 1160) {
    return 6;
  }
  if (contentWidth >= 880) {
    return 5;
  }
  if (contentWidth >= 600) {
    return 4;
  }
  return 3;
}
