import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:share_plus/share_plus.dart';

import '../app_state/appearance.dart';
import '../app_state/cast_prefs.dart';
import '../app_state/playback_prefs.dart';
import '../app_state/profile.dart';
import '../app_state/tv_prefs.dart';
import '../app_state/update_channel_prefs.dart';
import '../providers/data_providers.dart';
import '../providers/sync_providers.dart';
import '../services/diagnostic_log.dart';
import '../services/update_prompt.dart';
import '../services/update_service.dart';
import '../services/webdav_sync_settings.dart';
import '../theme/app_colors.dart';
import '../widgets/ambient_glow.dart';
import '../widgets/page_header.dart';
import '../widgets/page_layout.dart';
import '../widgets/pill_segmented_control.dart';
import '../widgets/setting_tile.dart';
import '../widgets/settings_group.dart';
import 'about_screen.dart';
import 'playback_settings_screen.dart';
import 'storage_settings_screen.dart';
import 'privacy_settings_screen.dart';
import 'sdk_debug_screen.dart';
import 'webdav_sync_screen.dart';

/// Menyembunyikan pintu masuk debug: hanya bila nickname eksak sama dengan nilai itu menampilkan "Debug SDK".
const String _debugNickname = 'Shangxuan';

/// Hasil dialog ekspor log diagnostik.
enum _ExportAction { copy, share }

/// Membuat teks laporan diagnostik (implementasi produksi lihat [DiagnosticLog.buildReport]).
typedef DiagnosticReportBuilder = Future<String> Function({
  required String appVersion,
  required String platform,
  required String osVersion,
});

class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key, this.buildDiagnosticReport});

  /// Bisa disisipkan saat pengujian; kosong gunakan [DiagnosticLog.instance].
  final DiagnosticReportBuilder? buildDiagnosticReport;

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  /// Titik jangkar untuk laman berbagi (iPad / macOS memerlukan ini), mengambil persegi panjang global dari baris pengaturan.
  final GlobalKey _exportTileKey = GlobalKey();

  bool _notificationsEnabled = true;
  bool _checkingUpdate = false;
  bool _exporting = false;
  int _desktopCategory = 0;
  String _currentVersion = '';

  /// "versi+nomor build", untuk laporan ekspor; kosong saat platform channel belum siap, ditandai sebagai "unknown" di laporan.
  String? _versionLabel;

  @override
  void initState() {
    super.initState();
    _loadVersion();
  }

  /// Nomor versi yang sebenarnya; saat plugin tidak terdaftar atau gagal membaca, tetapkan nilai kosong (tidak menampilkan versi).
  ///
  /// Hasil hanya untuk ditampilkan dan header laporan, proses ekspor tidak menunggu—saat platform channel abnormal, tidak boleh
  /// "Salin / Bagikan" selalu aktif.
  Future<void> _loadVersion() async {
    try {
      final PackageInfo info = await PackageInfo.fromPlatform();
      if (mounted) {
        setState(() {
          _currentVersion = info.version;
          _versionLabel = info.buildNumber.isEmpty
              ? info.version
              : '${info.version}+${info.buildNumber}';
        });
      }
    } catch (_) {
      // MissingPluginException: testing environment / plugin abnormal, tetapkan nilai null.
    }
  }

  /// Periksa pembaruan: bandingkan versi terbaru GitHub Release dengan versi saat ini, ada versi baru popup arahkan browser untuk unduh.
  Future<void> _checkUpdate() async {
    if (_checkingUpdate) {
      return;
    }
    setState(() => _checkingUpdate = true);
    await UpdatePrompt.check(context, currentVersion: _currentVersion);
    if (mounted) {
      setState(() => _checkingUpdate = false);
    }
  }

  /// Bar mode tampilan: mengikuti sistem / mode terang / mode gelap tiga kapsul, status langsung diikat.
  /// [appearanceMode] notifier, tidak lagi mempertahankan status sakelok ganda lokal.
  Widget _appearanceTile({bool showDivider = false}) {
    return ValueListenableBuilder<ThemeMode>(
      valueListenable: appearanceMode,
      builder: (BuildContext context, ThemeMode mode, _) => SettingTile(
        icon: Icons.brightness_auto_outlined,
        title: 'Mode Tampilan',
        showDivider: showDivider,
        trailing: PillSegmentedControl(
          labels: const <String>['Ikuti Sistem', 'Mode Terang', 'Mode Gelap'],
          selectedIndex: switch (mode) {
            ThemeMode.system => 0,
            ThemeMode.light => 1,
            ThemeMode.dark => 2,
          },
          segmentWidth: 68,
          onSelected: (int index) => saveAppearance(
            switch (index) {
              1 => ThemeMode.light,
              2 => ThemeMode.dark,
              _ => ThemeMode.system,
            },
          ),
        ),
      ),
    );
  }

  /// Ringkasan sisi kanan pengaturan pemutaran: kecepatan putar saat ini + resolusi default, memudahkan melihat preferensi pemutaran.
  String _playbackSummary(double rate, String definition) {
    final String speed = rate == rate.roundToDouble()
        ? rate.toStringAsFixed(0)
        : '$rate';
    return 'Kecepatan ${speed}x · ${playbackDefinitionLabel(definition)}';
  }

  /// Status di sisi kanan halaman pengaturan: belum dikonfigurasi / singkatan metode sinkronisasi saat ini.
  Widget _webDavTile(BuildContext context, WebDavSyncState? syncState) {
    final bool supported = WebDavSyncController.isSupported;
    return SettingTile(
      icon: Icons.cloud_sync_outlined,
      title: 'Sinkronisasi Cloud WebDAV',
      value: _syncSummary(syncState),
      trailing: supported
          ? null
          : Text(
              WebDavSyncController.unavailableMessage,
              style: TextStyle(
                color: context.colors.textSecondary,
                fontSize: 12,
              ),
            ),
      showDivider: false,
      onTap: supported ? () => openWebDavSync(context) : null,
    );
  }

  Widget _updateTile() {
    return SettingTile(
      icon: Icons.system_update_rounded,
      title: 'Periksa Pembaruan',
      value: _checkingUpdate
          ? 'Memeriksa…'
          : (_currentVersion.isEmpty ? null : 'v$_currentVersion'),
      onTap: _checkingUpdate ? null : _checkUpdate,
    );
  }

  /// Titik masuk saluran pembaruan: segmen kapsul inline, stabil / pra-rilis di atas, geser kiri-kanan untuk beralih.
  Widget _updateChannelTile() {
    return ValueListenableBuilder<UpdateChannel>(
      valueListenable: updateChannelNotifier,
      builder: (BuildContext context, UpdateChannel channel, _) => SettingTile(
        icon: Icons.alt_route_rounded,
        title: 'Saluran Pembaruan',
        trailing: PillSegmentedControl(
          labels: const <String>['Stabil', 'Pra-rilis'],
          selectedIndex: channel == UpdateChannel.prerelease ? 1 : 0,
          onSelected: (int index) => _selectUpdateChannel(
            index == 1 ? UpdateChannel.prerelease : UpdateChannel.stable,
          ),
        ),
      ),
    );
  }

  /// Setelah mengganti saluran, hapus cache pemeriksaan kedua saluran dan periksa ulang secara diam-diam.
  /// Hindari penggunaan hasil saluran lama dalam jendela cache 10 menit.
  Future<void> _selectUpdateChannel(UpdateChannel picked) async {
    if (picked == updateChannelNotifier.value) {
      return;
    }
    await saveUpdateChannel(picked);
    await UpdateService.clearCache();
    if (mounted && _currentVersion.isNotEmpty) {
      await UpdatePrompt.check(
        context,
        currentVersion: _currentVersion,
        silent: true,
      );
    }
  }

  String? _syncSummary(WebDavSyncState? state) {
    if (state == null) {
      return null;
    }
    if (!state.isConfigured) {
      return 'Belum dikonfigurasi';
    }
    return switch (state.settings.mode) {
      SyncMode.manual => 'Manual',
      SyncMode.daily => 'Setiap hari',
      SyncMode.onChange => 'Otomatis',
    };
  }

  /// Ekspor log diagnostik: jelaskan dulu pencatatan lokal dan cakupan berbagi, lalu salin atau bagikan sesuai pilihan pengguna.
  Future<void> _exportDiagnostics() async {
    if (_exporting) {
      return;
    }
    final _ExportAction? action = await showDialog<_ExportAction>(
      context: context,
      builder: (BuildContext dialogContext) => AlertDialog(
        title: const Text('Ekspor Log Diagnostik'),
        content: const Text(
          'Maksimal 300 peristiwa aplikasi & pemutaran dalam 48 jam terakhir hanya tercatat di perangkat, '
          'tetap bisa diekspor setelah mulai ulang, tidak diunggah otomatis.\n\n'
          'Laporan berisi versi aplikasi & sistem dan nama peristiwa tetap, tanpa teks error mentah, '
          'tautan pemutar, akun, atau kredensial WebDAV. Berbagi atau tidak kamu yang putuskan, '
          'Kamu bisa menyalin teks dulu untuk memeriksa sendiri.',
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('Batal'),
          ),
          TextButton(
            onPressed: () =>
                Navigator.of(dialogContext).pop(_ExportAction.copy),
            child: const Text('Salin Teks'),
          ),
          FilledButton(
            onPressed: () =>
                Navigator.of(dialogContext).pop(_ExportAction.share),
            child: const Text('Bagikan File'),
          ),
        ],
      ),
    );
    if (action == null || !mounted) {
      return;
    }
    _exporting = true;
    try {
      final String text =
          await (widget.buildDiagnosticReport ??
              DiagnosticLog.instance.buildReport)(
            appVersion: _versionLabel ?? 'Tidak diketahui',
            platform: Platform.operatingSystem,
            osVersion: Platform.operatingSystemVersion,
          );
      if (!mounted) {
        return;
      }
      if (action == _ExportAction.copy) {
        await Clipboard.setData(ClipboardData(text: text));
        _snack('Log diagnostik sudah disalin, langsung tempel & kirim');
      } else {
        final bool? shared = await _shareDiagnosticText(text);
        if (!mounted) {
          return;
        }
        if (shared == false) {
          _snack('Berbagi sistem tidak bisa dipanggil, salin teks lalu kirim manual');
        } else if (shared == true) {
          _snack('Diserahkan ke berbagi sistem');
        }
        // null: user membatalkan, atau plugin melaporkan 'tidak tersedia' —— hasil tidak bisa dikonfirmasi,
        // Tidak dianggap gagal juga tidak dianggap sukses, tidak ada notifikasi.
      }
    } catch (_) {
      // Laporan gagal membaca / clipboard / share tidak dilempar ke UI, beri tugas coba lagi nanti.
      _snack('Ekspor gagal, bisa dicoba lagi nanti');
    } finally {
      _exporting = false;
    }
  }

  /// Membuka bagikan sistem dengan file .txt UTF-8. true = terserahkan, false = plugin melempar error (gagal memanggil),
  /// null = user canceled or result cannot be confirmed (plugin reports unavailable).
  Future<bool?> _shareDiagnosticText(String text) async {
    // Lapisan berbagi iPad / macOS memerlukan anchor; dialog sudah ditutup, gunakan posisi bar pengaturan.
    final RenderBox? anchor =
        _exportTileKey.currentContext?.findRenderObject() as RenderBox?;
    final Offset center = anchor == null
        ? MediaQuery.sizeOf(context).center(Offset.zero)
        : anchor.localToGlobal(anchor.size.center(Offset.zero));
    final String stamp = DateTime.now()
        .toUtc()
        .toIso8601String()
        .replaceAll(RegExp(r'[-:.]'), '')
        .replaceFirst('T', '-');
    final String name = 'apexdrama-diagnostics-${stamp.substring(0, 15)}.txt';
    try {
      final ShareResult result = await SharePlus.instance.share(
        ShareParams(
          files: <XFile>[
            XFile.fromData(
              utf8.encode(text),
              mimeType: 'text/plain',
              name: name,
            ),
          ],
          fileNameOverrides: <String>[name],
          subject: 'Log Diagnostik ApexDrama',
          sharePositionOrigin: Rect.fromCenter(
            center: center,
            width: 1,
            height: 1,
          ),
        ),
      );
      return switch (result.status) {
        ShareResultStatus.success => true,
        // dismissed / unavailable tidak memberikan hasil sharing yang pasti: user mungkin sudah membatalkan,
        // mungkin plugin belum mengimplementasikan kemampuan melaporkan hasil (misal Windows), tidak tampilkan pesan apa pun.
        ShareResultStatus.dismissed || ShareResultStatus.unavailable => null,
      };
    } catch (_) {
      return false;
    }
  }

  void _snack(String message) {
    if (!mounted) {
      return;
    }
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _toggleIosCast(BuildContext context, bool enable) async {
    if (!enable) {
      await saveIosCastEnabled(false);
      return;
    }
    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext context) => AlertDialog(
        title: const Text('Aktifkan cast eksperimental'),
        content: const Text(
          'Paket self-sign iOS tidak mendukung pencarian TV di LAN otomatis; setelah aktif, masukkan IP TV manual di panel cast.\n\n'
          'Selama cast, jaga aplikasi tetap di depan dan jangan kunci layar: video didekripsi real-time di perangkat lalu dikirim ke TV, pindah ke latar akan memutus stream.',
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Batal'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Aktifkan'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await saveIosCastEnabled(true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final AppColors colors = context.colors;
    final bool isWide = MediaQuery.sizeOf(context).width >= 840;
    final double horizontal = horizontalFormPadding(context);
    final WebDavSyncState? syncState = WebDavSyncController.isSupported
        ? ref.watch(webDavSyncProvider).value
        : null;

    return Scaffold(
      backgroundColor: colors.page,
      body: AmbientGlow(
        child: Column(
          children: <Widget>[
            const PageHeader(title: 'Pengaturan'),
            Expanded(
              child: isWide
                  ? _buildDesktopSplitBody(context, colors, syncState)
                  : ListView(
                      padding: EdgeInsets.fromLTRB(
                        horizontal,
                        10,
                        horizontal,
                        28,
                      ),
                      children: <Widget>[
                  SettingsGroup(
                    children: <Widget>[_appearanceTile()],
                  ),
                  const SizedBox(height: 16),
                  SettingsGroup(
                    children: <Widget>[
                      _webDavTile(context, syncState),
                    ],
                  ),
                  const SizedBox(height: 16),
                  SettingsGroup(
                    children: <Widget>[
                      ValueListenableBuilder<double>(
                        valueListenable: playbackRateNotifier,
                        builder: (BuildContext context, double rate, _) {
                          return ValueListenableBuilder<String>(
                            valueListenable: preferredDefinitionNotifier,
                            builder:
                                (
                                  BuildContext context,
                                  String definition,
                                  Widget? child,
                                ) {
                                  return SettingTile(
                                    icon: Icons.play_circle_outline_rounded,
                                    title: 'Setelan Pemutaran',
                                    value: _playbackSummary(rate, definition),
                                    onTap: () =>
                                        openPlaybackSettings(context),
                                  );
                                },
                          );
                        },
                      ),
                      SettingTile(
                        icon: Icons.notifications_none_rounded,
                        title: 'Notifikasi',
                        trailing: Switch(
                          value: _notificationsEnabled,
                          onChanged: (bool value) =>
                              setState(() => _notificationsEnabled = value),
                          materialTapTargetSize:
                              MaterialTapTargetSize.shrinkWrap,
                        ),
                      ),
                      if (defaultTargetPlatform == TargetPlatform.iOS)
                        ValueListenableBuilder<bool>(
                          valueListenable: iosCastEnabledNotifier,
                          builder: (BuildContext context, bool enabled, _) {
                            return SettingTile(
                              icon: Icons.cast_rounded,
                              title: 'Cast ke TV(eksperimental)',
                              trailing: Switch(
                                value: enabled,
                                onChanged: (bool value) =>
                                    _toggleIosCast(context, value),
                                materialTapTargetSize:
                                    MaterialTapTargetSize.shrinkWrap,
                              ),
                            );
                          },
                        ),
                      // 'Mode remote TV': Android dan desktop bisa beralih, iOS adalah layar sentuh tanpa remote
                      // Tidak ditampilkan dalam skenario. Nilai default ditentukan oleh deteksi lingkungan TV saat startup (issue #88).
                      if (!kIsWeb && defaultTargetPlatform != TargetPlatform.iOS)
                        ValueListenableBuilder<bool>(
                          valueListenable: tvControlModeNotifier,
                          builder: (BuildContext context, bool enabled, _) {
                            return SettingTile(
                              icon: Icons.tv_rounded,
                              title: 'Mode Remote TV',
                              trailing: Switch(
                                value: enabled,
                                onChanged: (bool value) =>
                                    unawaited(saveTvControlMode(value)),
                                materialTapTargetSize:
                                    MaterialTapTargetSize.shrinkWrap,
                              ),
                            );
                          },
                        ),
                      if (UpdateService.isSupported) ...[_updateTile(), _updateChannelTile()],
                      SettingTile(
                        icon: Icons.lock_outline_rounded,
                        title: 'Setelan Privasi',
                        onTap: () => openPrivacySettings(context),
                      ),
                      ValueListenableBuilder<UserProfile>(
                        valueListenable: profileNotifier,
                        builder: (BuildContext context, UserProfile profile, _) {
                          // Sembunyikan debug entry secara default, hanya 'Shang Xuan' yang bisa melihat; dan hanya di build ini
                          // Tampilkan dengan SDK bridge (build terpotongan Linux tanpa bridge tidak menyediakan).
                          final bool sdkReady =
                              ref.read(dataModeProvider.notifier).sdkAvailable;
                          if (!sdkReady ||
                              profile.nickname.trim() != _debugNickname) {
                            return const SizedBox.shrink();
                          }
                          return SettingTile(
                            icon: Icons.bug_report_outlined,
                            title: 'Debug SDK',
                            onTap: () => Navigator.of(context).push(
                              MaterialPageRoute<void>(
                                builder: (BuildContext context) =>
                                    const SdkDebugScreen(),
                              ),
                            ),
                          );
                        },
                      ),
                      SettingTile(
                        key: _exportTileKey,
                        icon: Icons.file_download_outlined,
                        title: 'Ekspor Log Diagnostik',
                        onTap: _exporting ? null : _exportDiagnostics,
                      ),
                      SettingTile(
                        icon: Icons.cleaning_services_outlined,
                        title: 'Penyimpanan & Cache',
                        onTap: () => openStorageSettings(context),
                      ),
                      SettingTile(
                        icon: Icons.info_outline_rounded,
                        title: 'Tentang Kami',
                        value: _currentVersion.isEmpty
                            ? null
                            : 'v$_currentVersion',
                        showDivider: false,
                        onTap: () => Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (BuildContext context) =>
                                const AboutScreen(),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 18),
                  Center(
                    child: Text(
                      'ApexDrama · Drama seru selalu dekat',
                      style: TextStyle(
                        fontSize: 10,
                        height: 1.3,
                        color: colors.textTertiary,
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

  /// Pengaturan pusat dua kolom untuk desktop (lebar >= 840px): menu kategori kiri + panel pengaturan kanan.
  Widget _buildDesktopSplitBody(
    BuildContext context,
    AppColors colors,
    WebDavSyncState? syncState,
  ) {
    const List<(IconData, String)> categories = <(IconData, String)>[
      (Icons.dark_mode_outlined, 'Tampilan & Umum'),
      (Icons.play_circle_outline_rounded, 'Pemutaran & Sinkronisasi'),
      (Icons.lock_outline_rounded, 'Privasi & Penyimpanan'),
      (Icons.info_outline_rounded, 'Tentang & Pembaruan'),
    ];

    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1040),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(28, 12, 28, 28),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              SizedBox(
                width: 220,
                child: Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: colors.surface,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: colors.hairline, width: 0.8),
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      for (int i = 0; i < categories.length; i++)
                        Padding(
                          padding: EdgeInsets.only(
                            bottom: i == categories.length - 1 ? 0 : 4,
                          ),
                          child: Material(
                            color: _desktopCategory == i
                                ? colors.accentSoft
                                : Colors.transparent,
                            borderRadius: BorderRadius.circular(10),
                            clipBehavior: Clip.antiAlias,
                            child: InkWell(
                              onTap: () =>
                                  setState(() => _desktopCategory = i),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 11,
                                ),
                                child: Row(
                                  children: <Widget>[
                                    Icon(
                                      categories[i].$1,
                                      size: 18,
                                      color: _desktopCategory == i
                                          ? colors.accentText
                                          : colors.textSecondary,
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: Text(
                                        categories[i].$2,
                                        style: TextStyle(
                                          fontSize: 13.5,
                                          fontWeight: _desktopCategory == i
                                              ? FontWeight.w700
                                              : FontWeight.w500,
                                          color: _desktopCategory == i
                                              ? colors.accentText
                                              : colors.textPrimary,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 24),
              Expanded(
                child: ListView(
                  children: <Widget>[
                    Text(
                      categories[_desktopCategory].$2,
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                        color: colors.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 14),
                    ..._desktopCategoryPanels(context, syncState),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  List<Widget> _desktopCategoryPanels(
    BuildContext context,
    WebDavSyncState? syncState,
  ) {
    return switch (_desktopCategory) {
      0 => <Widget>[
        SettingsGroup(
          children: <Widget>[
            _appearanceTile(showDivider: true),
            SettingTile(
              icon: Icons.notifications_none_rounded,
              title: 'Notifikasi',
              showDivider: false,
              trailing: Switch(
                value: _notificationsEnabled,
                onChanged: (bool value) =>
                    setState(() => _notificationsEnabled = value),
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
            ),
            // Saklar sama dengan daftar layar sempit: letakkan juga di panel layar lebar desktop (issue #88).
            ValueListenableBuilder<bool>(
              valueListenable: tvControlModeNotifier,
              builder: (BuildContext context, bool enabled, _) {
                return SettingTile(
                  icon: Icons.tv_rounded,
                  title: 'Mode Remote TV',
                  showDivider: false,
                  trailing: Switch(
                    value: enabled,
                    onChanged: (bool value) =>
                        unawaited(saveTvControlMode(value)),
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                );
              },
            ),
          ],
        ),
      ],
      1 => <Widget>[
        SettingsGroup(
          children: <Widget>[
            ValueListenableBuilder<double>(
              valueListenable: playbackRateNotifier,
              builder: (BuildContext context, double rate, _) {
                return ValueListenableBuilder<String>(
                  valueListenable: preferredDefinitionNotifier,
                  builder: (BuildContext context, String definition, _) {
                    return SettingTile(
                      icon: Icons.play_circle_outline_rounded,
                      title: 'Setelan Pemutaran',
                      value: _playbackSummary(rate, definition),
                      onTap: () => openPlaybackSettings(context),
                    );
                  },
                );
              },
            ),
            _webDavTile(context, syncState),
          ],
        ),
      ],
      2 => <Widget>[
        SettingsGroup(
          children: <Widget>[
            SettingTile(
              icon: Icons.lock_outline_rounded,
              title: 'Setelan Privasi',
              onTap: () => openPrivacySettings(context),
            ),
            SettingTile(
              icon: Icons.cleaning_services_outlined,
              title: 'Penyimpanan & Cache',
              onTap: () => openStorageSettings(context),
            ),
            SettingTile(
              key: _exportTileKey,
              icon: Icons.file_download_outlined,
              title: 'Ekspor Log Diagnostik',
              showDivider: false,
              onTap: _exporting ? null : _exportDiagnostics,
            ),
          ],
        ),
        const SizedBox(height: 16),
        ValueListenableBuilder<UserProfile>(
          valueListenable: profileNotifier,
          builder: (BuildContext context, UserProfile profile, _) {
            final bool sdkReady =
                ref.read(dataModeProvider.notifier).sdkAvailable;
            if (!sdkReady || profile.nickname.trim() != _debugNickname) {
              return const SizedBox.shrink();
            }
            return SettingsGroup(
              children: <Widget>[
                SettingTile(
                  icon: Icons.bug_report_outlined,
                  title: 'Debug SDK',
                  showDivider: false,
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (BuildContext context) => const SdkDebugScreen(),
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ],
      _ => <Widget>[
        SettingsGroup(
          children: <Widget>[
            if (UpdateService.isSupported) ...[_updateTile(), _updateChannelTile()],
            SettingTile(
              icon: Icons.info_outline_rounded,
              title: 'Tentang Kami',
              value: _currentVersion.isEmpty ? null : 'v$_currentVersion',
              showDivider: false,
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (BuildContext context) => const AboutScreen(),
                ),
              ),
            ),
          ],
        ),
      ],
    };
  }
}
