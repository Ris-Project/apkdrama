import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Preferensi privasi dan telemetri anonim: default aktif, pengguna bisa mematikan kapan saja di "Setelan Privasi".
final ValueNotifier<bool> telemetryEnabledNotifier = ValueNotifier<bool>(true);

const String _kTelemetryEnabledKey = 'privacy.telemetryEnabled.v1';
const String _kInstallIdKey = 'privacy.installId.v1';

String _cachedInstallId = '';

/// ID instalasi acak anonim (hanya untuk dedup statistik keaktifan dan distribusi versi, kedaluwarsa saat uninstall atau reset).
String get anonymousInstallId => _cachedInstallId;

/// Saat start memulihkan preferensi privasi dan ID instalasi anonim (dipanggil sebelum runApp).
Future<void> loadPrivacyPrefs() async {
  try {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    telemetryEnabledNotifier.value =
        prefs.getBool(_kTelemetryEnabledKey) ?? true;
    String? id = prefs.getString(_kInstallIdKey);
    if (id == null || id.isEmpty) {
      id = _generateInstallId();
      await prefs.setString(_kInstallIdKey, id);
    }
    _cachedInstallId = id;
  } catch (_) {
    telemetryEnabledNotifier.value = true;
    _cachedInstallId = _cachedInstallId.isEmpty
        ? _generateInstallId()
        : _cachedInstallId;
  }
}

/// Memperbarui toggle telemetri anonim dan mempersistensikannya.
Future<void> saveTelemetryEnabled(bool enabled) async {
  telemetryEnabledNotifier.value = enabled;
  try {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kTelemetryEnabledKey, enabled);
  } catch (_) {
    // Disk write failure doesn't affect current session state.
  }
}

/// Reset ID instalasi anonim (bisa dipanggil saat pengguna ingin menyegarkan identitas anonim).
Future<void> resetAnonymousInstallId() async {
  final String next = _generateInstallId();
  _cachedInstallId = next;
  try {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kInstallIdKey, next);
  } catch (_) {
    // Abaikan exception saat menulis ke disk.
  }
}

String _generateInstallId() {
  final Random rng = Random.secure();
  final StringBuffer buf = StringBuffer();
  for (int i = 0; i < 16; i++) {
    buf.write(rng.nextInt(256).toRadixString(16).padLeft(2, '0'));
  }
  return buf.toString();
}
