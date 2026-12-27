import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show defaultTargetPlatform, TargetPlatform;
import 'package:flutter/material.dart';

import '../app_state/download_prefs.dart';
import '../data/remote/openhongguo_service.dart';
import '../services/cover_cache.dart';
import '../services/runtime_config.dart';
import '../theme/app_colors.dart';
import '../widgets/ambient_glow.dart';
import '../widgets/page_header.dart';
import '../widgets/page_layout.dart';
import '../widgets/setting_tile.dart';
import '../widgets/settings_group.dart';

/// Membuka halaman "Penyimpanan & Cache" (pintu masuk halaman setelan).
Future<void> openStorageSettings(BuildContext context) {
  return Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (BuildContext _) => const StorageSettingsScreen(),
    ),
  );
}

/// Penyimpanan dan cache: di sini hanya menampung "bisa dibersihkan kapan saja, tidak memengaruhi riwayat tontonan".
///
/// Riwayat tontonan, koleksi, preferensi pemutar adalah data pengguna, tidak ditaruh di halaman ini.
class StorageSettingsScreen extends StatefulWidget {
  const StorageSettingsScreen({super.key});

  @override
  State<StorageSettingsScreen> createState() => _StorageSettingsScreenState();
}

class _StorageSettingsScreenState extends State<StorageSettingsScreen> {
  bool _refreshing = false;
  bool _clearingCovers = false;
  int? _coverBytes;

  @override
  void initState() {
    super.initState();
    _loadCoverSize();
  }

  Future<void> _loadCoverSize() async {
    final int? bytes = await CoverCache.instance.sizeBytes();
    if (!mounted) {
      return;
    }
    setState(() => _coverBytes = bytes);
  }

  Future<void> _refreshRuntimeConfig() async {
    if (_refreshing) {
      return;
    }
    setState(() => _refreshing = true);
    String message;
    try {
      await RuntimeConfig.refreshNow();
      OpenhongguoService.clearSignerFallback();
      await OpenhongguoService.resetClient();
      message = RuntimeConfig.signerUrl.value.isEmpty
          ? 'Konfigurasi disegarkan, tetap memakai tanda tangan bawaan'
          : 'Konfigurasi disegarkan, layanan tanda tangan aktif';
    } catch (error) {
      message = 'Menyegarkan gagal, periksa jaringan lalu coba lagi';
    }
    if (!mounted) {
      return;
    }
    setState(() => _refreshing = false);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _clearCoverCache() async {
    if (_clearingCovers) {
      return;
    }
    setState(() => _clearingCovers = true);
    String message;
    try {
      await CoverCache.instance.clear();
      message = 'Cache sampul sudah dibersihkan';
    } catch (error) {
      message = 'Pembersihan gagal, coba lagi nanti';
    }
    if (!mounted) {
      return;
    }
    setState(() => _clearingCovers = false);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
    await _loadCoverSize();
  }

  Future<void> _pickDownloadDir() async {
    final Uri? dirUri = await FilePicker.pickDirectory(
      dialogTitle: 'Pilih Direktori Unduhan',
    );
    if (dirUri == null || !mounted) {
      return;
    }
    final String dir =
        dirUri.scheme == 'file' ? dirUri.toFilePath() : dirUri.toString();
    await saveCustomDownloadDir(dir);
    if (!mounted) {
      return;
    }
    setState(() {});
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Direktori unduhan diubah ke: $_shorten(dir)')),
    );
  }

  Future<void> _resetDownloadDir() async {
    await saveCustomDownloadDir('');
    if (!mounted) {
      return;
    }
    setState(() {});
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Direktori unduhan bawaan dipulihkan')),
    );
  }

  static String _shorten(String path) {
    final List<String> parts = path
        .replaceAll('\\', '/')
        .split('/')
        .where((String part) => part.isNotEmpty)
        .toList();
    return parts.length <= 2 ? path : '…/${parts.sublist(parts.length - 2).join('/')}';
  }

  static String _sizeText(int? bytes) {
    if (bytes == null) {
      return '—';
    }
    if (bytes < 1024) {
      return '$bytes B';
    }
    if (bytes < 1024 * 1024) {
      return '${(bytes / 1024).toStringAsFixed(0)} KB';
    }
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  static String _channelText(PlaybackChannel channel) {
    switch (channel) {
      case PlaybackChannel.auto:
        return 'Otomatis';
      case PlaybackChannel.v5:
        return 'V5';
      case PlaybackChannel.videoTab:
        return 'Saluran Cadangan';
      case PlaybackChannel.legacy:
        return 'API lama';
    }
  }

  @override
  Widget build(BuildContext context) {
    final double horizontal = horizontalFormPadding(context);
    return Scaffold(
      backgroundColor: context.colors.page,
      body: AmbientGlow(
        child: Column(
          children: <Widget>[
            const PageHeader(title: 'Penyimpanan & Cache'),
            Expanded(
              child: ListView(
                padding: EdgeInsets.fromLTRB(horizontal, 10, horizontal, 28),
                children: <Widget>[
                  const SettingsSectionTitle(text: 'Jalur Pemutaran'),
                  SettingsGroup(
                    children: <Widget>[
                      ValueListenableBuilder<PlaybackChannel>(
                        valueListenable: RuntimeConfig.playbackChannel,
                        builder:
                            (
                              BuildContext context,
                              PlaybackChannel channel,
                              Widget? child,
                            ) =>
                                SettingTile(
                                  icon: Icons.alt_route_rounded,
                                  title: 'Saluran alamat saat ini',
                                  value: _channelText(channel),
                                ),
                      ),
                      ValueListenableBuilder<String>(
                        valueListenable: RuntimeConfig.signerUrl,
                        builder:
                            (
                              BuildContext context,
                              String url,
                              Widget? child,
                            ) =>
                                SettingTile(
                                  icon: Icons.verified_user_outlined,
                                  title: 'Layanan Tanda Tangan',
                                  value: OpenhongguoService.signerFallbackActive
                                      ? 'Kembali ke bawaan'
                                      : (url.isEmpty ? 'Bawaan' : 'Aktif'),
                                  showDivider: false,
                                ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  const SettingsSectionTitle(text: 'Segarkan Konfigurasi'),
                  SettingsGroup(
                    children: <Widget>[
                      SettingTile(
                        icon: Icons.refresh_rounded,
                        title: 'Segarkan Konfigurasi Runtime',
                        value: _refreshing ? 'Menyegarkan…' : null,
                        showDivider: false,
                        onTap: _refreshing ? null : _refreshRuntimeConfig,
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  const SettingsSectionTitle(text: 'Unduhan'),
                  SettingsGroup(
                    children: <Widget>[
                      ValueListenableBuilder<String>(
                        valueListenable: customDownloadDirNotifier,
                        builder: (BuildContext context, String custom, _) {
                          final bool android =
                              defaultTargetPlatform == TargetPlatform.android;
                          final bool ios =
                              defaultTargetPlatform == TargetPlatform.iOS;
                          return SettingTile(
                            icon: Icons.folder_outlined,
                            title: 'Direktori Unduhan',
                            value: android || ios
                                ? 'Direktori privat aplikasi'
                                : (custom.isEmpty
                                    ? 'Bawaan(direktori video)'
                                    : _shorten(custom)),
                            showDivider: !android && !ios,
                            onTap: android || ios ? null : _pickDownloadDir,
                          );
                        },
                      ),
                      ValueListenableBuilder<String>(
                        valueListenable: customDownloadDirNotifier,
                        builder: (BuildContext context, String custom, _) {
                          final bool android =
                              defaultTargetPlatform == TargetPlatform.android;
                          final bool ios =
                              defaultTargetPlatform == TargetPlatform.iOS;
                          if (android || ios || custom.isEmpty) {
                            return const SizedBox.shrink();
                          }
                          return SettingTile(
                            icon: Icons.restart_alt_rounded,
                            title: 'Pulihkan Direktori Bawaan',
                            showDivider: false,
                            onTap: _resetDownloadDir,
                          );
                        },
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  const SettingsSectionTitle(text: 'Cache Disk'),
                  SettingsGroup(
                    children: <Widget>[
                      SettingTile(
                        icon: Icons.image_outlined,
                        title: 'Bersihkan Cache Sampul',
                        value: _clearingCovers ? 'Membersihkan…' : _sizeText(_coverBytes),
                        showDivider: false,
                        onTap: _clearingCovers ? null : _clearCoverCache,
                      ),
                    ],
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(4, 14, 4, 0),
                    child: Text(
                      'Riwayat tontonan, favorit, preferensi pemutaran tidak dibersihkan di sini; '
                      'Cache alamat pemutar & daftar drama hanya di memori, mulai ulang aplikasi akan mengosongkannya.',
                      style: TextStyle(
                        fontSize: 12,
                        height: 1.5,
                        color: context.colors.textTertiary,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
