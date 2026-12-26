import 'dart:io';

import 'package:flutter/foundation.dart' show debugPrint, kIsWeb;
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

/// Notifikasi sistem saat unduhan episode selesai.
///
/// Notifikasi muncul juga saat aplikasi berpindah ke latar (proses masih
/// hidup). Android 13+ butuh izin POST_NOTIFICATIONS: diminta sekali saat
/// pengguna mulai mengunduh; bila ditolak, pengguna tetap mendapat umpan
/// balik snackbar di dalam aplikasi. Gagal inisialisasi tidak pernah
/// mengganggu unduhan itu sendiri.
///
/// Fitur unduhan berjalan di Android; platform lain langsung dilewati.
class DownloadNotifier {
  DownloadNotifier._();

  static final FlutterLocalNotificationsPlugin _plugin =
      FlutterLocalNotificationsPlugin();

  static bool _initialized = false;
  static final bool _failed = false;

  static const String _channelId = 'unduhan_apexdrama';
  static const String _channelName = 'Unduhan ApexDrama';
  static const String _channelDescription =
      'Pemberitahuan ketika unduhan episode selesai';

  static int _notificationId = 1000;

  /// true bila platform ini memakai notifikasi lokal (hanya Android).
  static bool get supported => !kIsWeb && Platform.isAndroid && !_failed;

  /// Minta izin notifikasi (Android 13+). Aman dipanggil berulang;
  /// hanya benar-benar menampilkan dialog bila izin belum diberikan.
  static Future<void> requestPermission() async {
    if (!supported) {
      return;
    }
    try {
      await _ensureInit();
      final AndroidFlutterLocalNotificationsPlugin? android =
          _plugin.resolvePlatformSpecificImplementation<
              AndroidFlutterLocalNotificationsPlugin>();
      await android?.requestNotificationsPermission();
    } catch (error) {
      debugPrint('DownloadNotifier requestPermission gagal: $error');
    }
  }

  /// Tampilkan notifikasi "unduhan selesai". Selalu selesai tanpa melempar.
  static Future<void> showCompleted({
    required String dramaTitle,
    required int episodeNumber,
  }) async {
    if (!supported) {
      return;
    }
    try {
      await _ensureInit();
      final AndroidNotificationDetails androidDetails =
          AndroidNotificationDetails(
        _channelId,
        _channelName,
        channelDescription: _channelDescription,
        importance: Importance.high,
        priority: Priority.high,
        category: AndroidNotificationCategory.status,
        showWhen: true,
      );
      await _plugin.show(
        _notificationId++,
        'Unduhan selesai',
        '$dramaTitle - Episode $episodeNumber sudah terunduh',
        NotificationDetails(android: androidDetails),
      );
    } catch (error) {
      debugPrint('DownloadNotifier showCompleted gagal: $error');
    }
  }

  /// Inisialisasi plugin sekali per sesi. Tanpa callback tap (notifikasi
  /// informasional; tidak perlu membuka halaman tertentu).
  static Future<void> _ensureInit() async {
    if (_initialized) {
      return;
    }
    const AndroidInitializationSettings androidInit =
        AndroidInitializationSettings('@mipmap/ic_launcher');
    const InitializationSettings settings = InitializationSettings(
      android: androidInit,
    );
    await _plugin.initialize(settings);
    // Pastikan channel sudah ada sebelum notifikasi pertama dikirim.
    final AndroidFlutterLocalNotificationsPlugin? android =
        _plugin.resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin>();
    await android?.createNotificationChannel(
      const AndroidNotificationChannel(
        _channelId,
        _channelName,
        description: _channelDescription,
        importance: Importance.high,
      ),
    );
    _initialized = true;
  }
}
