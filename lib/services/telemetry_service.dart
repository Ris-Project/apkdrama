import 'dart:async';
import 'dart:convert';
import 'dart:io' show HttpClient, HttpClientRequest, HttpClientResponse, Platform;

import 'package:flutter/foundation.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../app_state/privacy_prefs.dart';

/// Alamat penerimaan backend telemetri ringan buatan sendiri.
///
/// Bisa ditimpa saat build lewat `--dart-define=TELEMETRY_ENDPOINT=https://...`;
/// Default menunjuk sub-path situs resmi. String kosong melaporkan dilewati diam-diam.
const String kTelemetryEndpoint = String.fromEnvironment(
  'TELEMETRY_ENDPOINT',
  defaultValue: 'https://apexdrama.sxapex.com/api/telemetry',
);

/// Layanan telemetri anonim minimal:
/// - Patuh penuh pada [telemetryEnabledNotifier], setelah dimatikan tidak mengirim permintaan apa pun.
/// - Hanya melaporkan ID instalasi anonim, versi aplikasi, platform dan nama event, sama sekali tidak membawa data pribadi atau data tontonan.
/// - Sepenuhnya asinkron, timeout pendek, error ditelan diam-diam, sama sekali tidak mengganggu pengalaman alur utama.
class TelemetryService {
  TelemetryService._();

  static final TelemetryService instance = TelemetryService._();

  static const Duration _timeout = Duration(seconds: 3);

  String? _appVersion;

  /// Laporkan event cold start (dipanggil asinkron setelah runApp, tidak memblokir frame pertama).
  void trackAppLaunch() {
    unawaited(track('app_launch'));
  }

  /// Laporkan satu event anonim.
  Future<void> track(
    String event, {
    Map<String, Object?> extra = const <String, Object?>{},
  }) async {
    if (!telemetryEnabledNotifier.value) {
      return;
    }
    if (kTelemetryEndpoint.isEmpty) {
      return;
    }
    final Uri? uri = Uri.tryParse(kTelemetryEndpoint);
    if (uri == null || !uri.hasScheme) {
      return;
    }
    final String version = await _resolveVersion();
    final Map<String, Object?> payload = <String, Object?>{
      'event': event,
      'install_id': anonymousInstallId,
      'app_version': version,
      'platform': _platformName(),
      'ts': DateTime.now().toUtc().toIso8601String(),
      if (extra.isNotEmpty) 'extra': extra,
    };
    await _postJson(uri, payload);
  }

  Future<String> _resolveVersion() async {
    if (_appVersion != null) {
      return _appVersion!;
    }
    try {
      final PackageInfo info = await PackageInfo.fromPlatform();
      _appVersion = '${info.version}+${info.buildNumber}';
    } catch (_) {
      _appVersion = 'unknown';
    }
    return _appVersion!;
  }

  String _platformName() {
    if (kIsWeb) {
      return 'web';
    }
    return Platform.operatingSystem;
  }

  Future<void> _postJson(Uri uri, Map<String, Object?> payload) async {
    final HttpClient client = HttpClient()..connectionTimeout = _timeout;
    try {
      final HttpClientRequest request = await client
          .postUrl(uri)
          .timeout(_timeout);
      request.headers.set('content-type', 'application/json; charset=utf-8');
      request.add(utf8.encode(jsonEncode(payload)));
      final HttpClientResponse response = await request.close().timeout(
        _timeout,
      );
      await response.drain<void>().timeout(_timeout);
    } catch (_) {
      // Gagal telemetri diabaikan diam-diam, tidak mengganggu pengguna.
    } finally {
      client.close(force: true);
    }
  }
}
