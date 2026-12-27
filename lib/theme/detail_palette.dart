import 'package:flutter/material.dart';

import 'app_colors.dart';

/// Skema warna halaman detail: mengikuti terang/gelap global, tidak lagi terkunci gelap.
///
/// Gelap mempertahankan kesan imersif semula (dasar hampir hitam, teks putih semi-transparan), terang berganti ke
/// Dasar putih hangat + teks gelap-terang dan warna brand. Halaman detail dan badan dua kolom desktop-nya mengambil warna dari sini seragam.
@immutable
class DetailPalette {
  const DetailPalette({
    required this.isDark,
    required this.background,
    required this.surface,
    required this.surfaceMuted,
    required this.hairline,
    required this.textPrimary,
    required this.textSecondary,
    required this.textTertiary,
    required this.textDisabled,
    required this.icon,
    required this.accent,
    required this.accentBright,
    required this.accentText,
    required this.accentSoft,
    required this.accentSoftBorder,
    required this.chipSelectedBg,
    required this.chipSelectedFg,
    required this.episodeSelectedBg,
    required this.episodeSelectedFg,
    required this.posterBorder,
    required this.posterShadow,
  });

  final bool isDark;

  /// Warna latar belakang halaman.
  final Color background;

  /// Bagian bawah panel utama/kartu (panel pemilihan episode di kanan, blok deskripsi, dll).
  final Color surface;

  /// Dasar elemen sekunder di dalam panel (format default nomor episode, label, tombol musim/interval belum dipilih).
  final Color surfaceMuted;

  final Color hairline;
  final Color textPrimary;
  final Color textSecondary;
  final Color textTertiary;
  final Color textDisabled;
  final Color icon;
  final Color accent;

  /// Skor/favorit dll. memerlukan warna highlight merek yang lebih cerah.
  final Color accentBright;
  final Color accentText;
  final Color accentSoft;
  final Color accentSoftBorder;

  /// Mode terpilih dengan latar belakang terang dan teks gelap (nomor episode di mobile, chip musim, musim dan episode di desktop).
  final Color chipSelectedBg;
  final Color chipSelectedFg;

  /// Warna merek solid untuk keadaan terpilih (grid pilihan episode di desktop).
  final Color episodeSelectedBg;
  final Color episodeSelectedFg;

  final Color posterBorder;
  final Color posterShadow;

  static DetailPalette of(BuildContext context) {
    final AppColors colors = context.colors;
    if (context.isDark) {
      return DetailPalette(
        isDark: true,
        background: AppTokens.detailBackground,
        surface: AppTokens.immersiveSurface,
        surfaceMuted: AppTokens.immersiveSurfaceRaised,
        hairline: AppTokens.immersiveHairline,
        textPrimary: Colors.white,
        textSecondary: Colors.white.withValues(alpha: 0.72),
        textTertiary: Colors.white.withValues(alpha: 0.48),
        textDisabled: Colors.white.withValues(alpha: 0.34),
        icon: Colors.white,
        accent: colors.brand,
        accentBright: AppTokens.immersiveAccentBright,
        accentText: colors.accentText,
        accentSoft: colors.accentSoft,
        accentSoftBorder: colors.accentSoftBorder,
        chipSelectedBg: const Color(0xFFE6E4EA),
        chipSelectedFg: AppTokens.immersiveAccentDeep,
        episodeSelectedBg: AppTokens.immersiveAccentDeep,
        episodeSelectedFg: colors.onBrand,
        posterBorder: Colors.white.withValues(alpha: 0.08),
        posterShadow: Colors.black.withValues(alpha: 0.35),
      );
    }
    return DetailPalette(
      isDark: false,
      background: colors.page,
      surface: colors.surface,
      surfaceMuted: colors.surfaceMuted,
      hairline: colors.hairline,
      textPrimary: colors.textPrimary,
      textSecondary: colors.textSecondary,
      textTertiary: colors.textTertiary,
      textDisabled: colors.textTertiary.withValues(alpha: 0.55),
      icon: colors.textPrimary,
      accent: colors.brand,
      accentBright: colors.brand,
      accentText: colors.accentText,
      accentSoft: colors.accentSoft,
      accentSoftBorder: colors.accentSoftBorder,
      chipSelectedBg: colors.accentSoft,
      chipSelectedFg: colors.accentText,
      episodeSelectedBg: colors.brandDeep,
      episodeSelectedFg: colors.onBrand,
      posterBorder: colors.hairline,
      posterShadow: colors.shadow,
    );
  }
}
