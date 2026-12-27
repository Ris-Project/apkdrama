import 'dart:io' show Platform;

import 'package:flutter/material.dart';

import 'app_colors.dart';

abstract final class AppTheme {
  /// Satukan font untuk teks Tionghoa.
  ///
  /// Di Windows, teks default adalah Segoe UI, yang tidak memiliki bentuk huruf Cina, setiap karakter Cina harus kembali ke
  /// Microsoft YaHei; dan saat perubahan berat huruf, akan memilih berbagai macam tampilan huruf (Regular / Bold / Bold sintetis),
  /// Jadi dalam satu layar, teks Hanzi, angka, dan Inggris terlihat seperti font yang berbeda. Di sini kita tetapkan satu set untuk platform.
  /// Keluarga font dengan prioritas bahasa Mandarin, huruf dan angka Mandarin-Inggris berasal dari sumber yang sama. Android sendiri menggunakan Noto untuk Mandarin dan Inggris secara terintegrasi,
  /// pertahankan default sistem, untuk menghindari penentuan font family yang tidak ada malah membuat tampilan lebih kacau.
  static String? get _platformFontFamily {
    if (Platform.isWindows) {
      return 'Microsoft YaHei UI';
    }
    if (Platform.isMacOS || Platform.isIOS) {
      return 'PingFang SC';
    }
    return null;
  }

  /// Rantai fallback font: saat font platform utama tidak ada, coba secara berurutan, kembali ke font sistem default.
  static const List<String> _fontFamilyFallback = <String>[
    'Microsoft YaHei UI',
    'Microsoft YaHei',
    'PingFang SC',
    'Noto Sans CJK SC',
    'Source Han Sans SC',
  ];

  static ThemeData get light => _build(Brightness.light, AppColors.light);

  static ThemeData get dark => _build(Brightness.dark, AppColors.dark);

  static ThemeData _build(Brightness brightness, AppColors palette) {
    final ThemeData base = ThemeData(
      useMaterial3: true,
      brightness: brightness,
      colorScheme: ColorScheme.fromSeed(
        seedColor: palette.brand,
        brightness: brightness,
      ),
    );

    final ColorScheme scheme = base.colorScheme.copyWith(
      primary: palette.brand,
      onPrimary: palette.onBrand,
      primaryContainer: palette.accentSoft,
      onPrimaryContainer: palette.accentText,
      secondary: AppTokens.goldDeep,
      onSecondary: const Color(0xFF2E1B00),
      surface: palette.surface,
      onSurface: palette.textPrimary,
      surfaceContainerHighest: palette.surfaceMuted,
      outline: palette.hairline,
      outlineVariant: palette.hairline,
      surfaceTint: Colors.transparent,
    );

    final TextTheme baseText = base.textTheme;
    final TextTheme textTheme = baseText
        .copyWith(
          displaySmall: baseText.displaySmall?.copyWith(
            fontSize: 28,
            fontWeight: FontWeight.w800,
            height: 1.22,
          ),
          headlineSmall: baseText.headlineSmall?.copyWith(
            fontSize: 22,
            fontWeight: FontWeight.w700,
            height: 1.3,
          ),
          titleLarge: baseText.titleLarge?.copyWith(
            fontSize: 18,
            fontWeight: FontWeight.w700,
            height: 1.35,
          ),
          titleMedium: baseText.titleMedium?.copyWith(
            fontSize: 16,
            fontWeight: FontWeight.w600,
            height: 1.4,
          ),
          titleSmall: baseText.titleSmall?.copyWith(
            fontSize: 14,
            fontWeight: FontWeight.w600,
            height: 1.35,
          ),
          bodyLarge: baseText.bodyLarge?.copyWith(fontSize: 15, height: 1.5),
          bodyMedium: baseText.bodyMedium?.copyWith(fontSize: 14, height: 1.5),
          bodySmall: baseText.bodySmall?.copyWith(fontSize: 12, height: 1.45),
          labelLarge: baseText.labelLarge?.copyWith(
            fontSize: 14,
            fontWeight: FontWeight.w600,
          ),
          labelMedium: baseText.labelMedium?.copyWith(
            fontSize: 12,
            fontWeight: FontWeight.w500,
          ),
          labelSmall: baseText.labelSmall?.copyWith(
            fontSize: 10,
            fontWeight: FontWeight.w500,
          ),
        )
        .apply(
          bodyColor: palette.textPrimary,
          displayColor: palette.textPrimary,
        );

    return ThemeData(
      useMaterial3: true,
      brightness: brightness,
      fontFamily: _platformFontFamily,
      fontFamilyFallback: _fontFamilyFallback,
      colorScheme: scheme,
      scaffoldBackgroundColor: palette.page,
      canvasColor: palette.page,
      cardColor: palette.surface,
      dividerColor: palette.hairline,
      textTheme: textTheme,
      extensions: <ThemeExtension<dynamic>>[palette],
      splashFactory: InkSparkle.splashFactory,
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith<Color>((
          Set<WidgetState> states,
        ) {
          return states.contains(WidgetState.selected)
              ? Colors.white
              : palette.surface;
        }),
        trackColor: WidgetStateProperty.resolveWith<Color>((
          Set<WidgetState> states,
        ) {
          return states.contains(WidgetState.selected)
              ? palette.brand
              : palette.surfaceMuted;
        }),
        trackOutlineColor: const WidgetStatePropertyAll<Color>(
          Colors.transparent,
        ),
      ),
      progressIndicatorTheme: ProgressIndicatorThemeData(
        color: palette.brand,
        linearTrackColor: palette.surfaceMuted,
      ),
    );
  }
}
