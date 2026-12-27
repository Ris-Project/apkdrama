import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../widgets/simple_markdown.dart';
import '../app_state/update_channel_prefs.dart';
import 'update_in_app.dart';
import 'update_notes.dart';
import 'update_service.dart';

/// Memeriksa pembaruan dan memunculkan popup sesuai kebutuhan. Dipakai bersama halaman setelan / halaman "Saya" (dengan info masukan), saat start
/// memakai [silent]: gagal, sudah terbaru semuanya senyap, hanya menemukan versi baru baru popup.
///
/// Popup menyediakan dua (iOS tiga) cara pembaruan:
/// - Unduhan koneksi langsung: dari dalam aplikasi lewat rantai relay lokal dan lolos verifikasi integritas (lihat
///   ([UpdateDownloader] / [UpdateInApp]), saat paket terpercaya tidak didapat fallback ke unduhan web;
/// - Unduhan web: membuka browser ke halaman unduhan (perilaku lama).
/// - Sideload langsung di iOS: saat terdeteksi SideStore / AltStore terinstal, tautan langsung IPA
///   diberikan ke sana (`<scheme>://install?url=…`), alat yang mengunduh, menandatangani, menginstal;
///   Tidak ditampilkan bila belum terinstal atau alamat bukan tautan langsung IPA.
class UpdatePrompt {
  const UpdatePrompt._();

  static Future<void> check(
    BuildContext context, {
    required String currentVersion,
    bool silent = false,
  }) async {
    if (!UpdateService.isSupported) {
      return;
    }
    UpdateInfo? update;
    String? error;
    try {
      update = await UpdateService.check(
        currentVersion,
        channel: updateChannelNotifier.value,
      );
    } on UpdateException catch (e) {
      error = e.message;
    } catch (_) {
      error = 'Jaringan bermasalah, coba lagi nanti';
    }
    if (!context.mounted) {
      return;
    }
    void snack(String message) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(message)));
    }

    if (error != null) {
      if (!silent) {
        snack('Pemeriksaan gagal: $error');
      }
      return;
    }
    if (update == null) {
      if (!silent) {
        snack('Versi sudah yang terbaru');
      }
      return;
    }
    // macOS tidak menawarkan 'unduh langsung' di dalam aplikasi: paketnya adalah zip, setelah diunduh hanya bisa dibuka dengan program default sistem
    // Buka (lokasi di file explorer), sedangkan penggantian .app yang berjalan perlu membunuh diri sendiri terlebih dahulu lalu memulai helper
    // Proses——tidak layak dalam skenario distribusi. macOS beri langsung unduh web, user seret sendiri ke 'Aplikasi
    // Program'. Ini juga mengatasi masalah open_filex yang tidak memiliki implementasi untuk macOS.
    // iOS juga tidak memberikan 'unduh langsung' (unduhan di dalam aplikasi juga tidak bisa diinstal): paketnya adalah IPA yang tidak ditandatangani,
    // Hanya bisa di-side load menggunakan alat seperti AltStore / SideStore. Saat mendeteksi alat sudah terpasang, ubah ke
    // Scheme instalasi langsung, alat akan mengunduh, menandatangani, dan menginstal sendiri; jika tidak terpasang, hanya berikan unduhan web.
    final bool inAppDownload = !Platform.isMacOS && !Platform.isIOS;
    final String? sideloadScheme = Platform.isIOS
        ? await _detectSideloadScheme()
        : null;
    final String? sideloadUrl = buildSideloadInstallUrl(
      scheme: sideloadScheme,
      downloadUrl: update.downloadUrl,
    );
    if (!context.mounted) {
      return;
    }
    // Badge unduhan, link, dan gambar di teks utama adalah noise di popup (popup memiliki tombol unduh sendiri),
    // Satukan menjadi teks murni; gunakan fallback text ketika seluruh bagian kosong.
    final String notes = UpdateNotes.sanitize(update.notes);
    await showDialog<void>(
      context: context,
      builder: (BuildContext dialogContext) => AlertDialog(
        title: Text(
          update!.isPrerelease
              ? 'Versi baru ditemukan v${update.version}(pra-rilis)'
              : 'Versi baru ditemukan v${update.version}',
        ),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 320),
          child: SingleChildScrollView(
            child: SimpleMarkdown(
              notes.isEmpty ? 'Optimalisasi performa dan perbaikan masalah.' : notes,
            ),
          ),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('Nanti'),
          ),
          TextButton(
            onPressed: () {
              Navigator.of(dialogContext).pop();
              UpdateInApp.openWeb(update!.downloadUrl);
            },
            child: const Text('Unduh via web'),
          ),
          if (inAppDownload)
            FilledButton(
              onPressed: () {
                Navigator.of(dialogContext).pop();
                UpdateInApp.start(context, update!, snack);
              },
              child: const Text('Unduh langsung'),
            ),
          if (sideloadUrl != null)
            FilledButton(
              onPressed: () {
                Navigator.of(dialogContext).pop();
                _openSideloadInstall(
                  context,
                  sideloadUrl,
                  update!.downloadUrl,
                  snack,
                );
              },
              child: Text(
                sideloadScheme == 'sidestore'
                    ? 'Instal via SideStore'
                    : 'Instal via AltStore',
              ),
            ),
        ],
      ),
    );
  }

  /// Deteksi alat side-load yang sudah terpasang di iOS (SideStore diutamakan, kemudian AltStore).
  /// Deteksi memerlukan deklarasi `LSApplicationQueriesSchemes` di Info.plist untuk kedua skema ini
  /// scheme (see ios/Runner/Info.plist), if not declared `canLaunchUrl` is always false.
  /// Tangani deteksi anomali (lingkungan tanpa saluran uji) sebagai belum terpasang, tidak menghambat popup.
  static Future<String?> _detectSideloadScheme() async {
    bool sideStoreInstalled = false;
    bool altStoreInstalled = false;
    try {
      sideStoreInstalled = await canLaunchUrl(Uri.parse('sidestore://'));
    } on Object {
      sideStoreInstalled = false;
    }
    try {
      altStoreInstalled = await canLaunchUrl(Uri.parse('altstore://'));
    } on Object {
      altStoreInstalled = false;
    }
    return pickSideloadScheme(
      sideStoreInstalled: sideStoreInstalled,
      altStoreInstalled: altStoreInstalled,
    );
  }

  /// Jika kedua alat terpasang, utamakan SideStore: berjalan di perangkat, tidak perlu komputer terus-menerus
  /// AltServer; kemudian AltStore; tidak terinstal kembalikan null.
  static String? pickSideloadScheme({
    required bool sideStoreInstalled,
    required bool altStoreInstalled,
  }) {
    if (sideStoreInstalled) {
      return 'sidestore';
    }
    if (altStoreInstalled) {
      return 'altstore';
    }
    return null;
  }

  /// Hanya untuk pengujian: ekspos [pickSideloadScheme] (deteksi melalui channel platform, tidak terdeteksi di sisi host).
  @visibleForTesting
  static String? pickSideloadSchemeForTest({
    required bool sideStoreInstalled,
    required bool altStoreInstalled,
  }) => pickSideloadScheme(
    sideStoreInstalled: sideStoreInstalled,
    altStoreInstalled: altStoreInstalled,
  );

  /// Membuat tautan instalasi langsung alat side-load: `<scheme>://install?url=<IPA tautan langsung>`.
  /// scheme is empty (tool not detected) or download URL is not direct IPA link (like fallback to
  /// Saat di halaman Release) kembalikan null, oleh pemanggil untuk menyembunyikan tombol instalasi langsung.
  static String? buildSideloadInstallUrl({
    required String? scheme,
    required String downloadUrl,
  }) {
    if (scheme == null || scheme.isEmpty) {
      return null;
    }
    final Uri? uri = Uri.tryParse(downloadUrl);
    if (uri == null || !uri.path.toLowerCase().endsWith('.ipa')) {
      return null;
    }
    return '$scheme://install?url=${Uri.encodeComponent(downloadUrl)}';
  }

  /// Hanya untuk pengujian: ekspos [buildSideloadInstallUrl].
  @visibleForTesting
  static String? buildSideloadInstallUrlForTest({
    required String? scheme,
    required String downloadUrl,
  }) => buildSideloadInstallUrl(scheme: scheme, downloadUrl: downloadUrl);

  /// Buka alat side-load untuk instalasi langsung: alat mengunduh IPA sendiri dan menandatangani dengan Apple ID pengguna untuk menginstal,
  /// Aplikasi tidak dapat menerima hasil instalasi. Gagal memanggil fallback ke unduhan web.
  static Future<void> _openSideloadInstall(
    BuildContext context,
    String installUrl,
    String downloadUrl,
    void Function(String message) snack,
  ) async {
    bool opened = false;
    try {
      opened = await launchUrl(
        Uri.parse(installUrl),
        mode: LaunchMode.externalApplication,
      );
    } on Object {
      opened = false;
    }
    if (!context.mounted || opened) {
      return;
    }
    snack('Alat sideload gagal dibuka, halaman unduhan web dibuka');
    UpdateInApp.openWeb(downloadUrl);
  }
}
