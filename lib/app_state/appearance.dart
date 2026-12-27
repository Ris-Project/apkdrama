import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Mode tampilan global, digerakkan grup "Tampilan" di halaman setelan; dipersistensi antar sesi.
final ValueNotifier<ThemeMode> appearanceMode =
    ValueNotifier<ThemeMode>(ThemeMode.system);

const String _kAppearanceKey = 'appearance.mode';

/// Saat start memulihkan setelan terakhir (dipanggil sebelum runApp).
Future<void> loadAppearance() async {
  final SharedPreferences prefs = await SharedPreferences.getInstance();
  final String stored = prefs.getString(_kAppearanceKey) ?? '';
  appearanceMode.value = switch (stored) {
    'light' => ThemeMode.light,
    'dark' => ThemeMode.dark,
    _ => ThemeMode.system,
  };
}

/// Menyimpan setelan tampilan; menulis ode] sekaligus menyinkronkan ke notifier.
Future<void> saveAppearance(ThemeMode mode) async {
  appearanceMode.value = mode;
  final SharedPreferences prefs = await SharedPreferences.getInstance();
  await prefs.setString(_kAppearanceKey, switch (mode) {
    ThemeMode.light => 'light',
    ThemeMode.dark => 'dark',
    ThemeMode.system => 'system',
  });
}
