import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../app_state/update_channel_prefs.dart';
import '../providers/sync_providers.dart';
import '../services/update_mirror_probe.dart';
import '../services/update_prompt.dart';
import '../services/update_service.dart';
import '../theme/app_colors.dart';
import '../widgets/ambient_glow.dart';
import '../widgets/app_bottom_nav.dart';
import '../widgets/app_side_nav.dart';
import '../widgets/update_channel_guide.dart';
import 'category_screen.dart';
import 'following_screen.dart';
import 'home_screen.dart';
import 'profile_screen.dart';
import 'rank_screen.dart';
import 'recent_updates_screen.dart';
import 'watch_feed_screen.dart';

class AppShell extends ConsumerStatefulWidget {
  const AppShell({super.key});

  @override
  ConsumerState<AppShell> createState() => _AppShellState();
}

class _AppShellState extends ConsumerState<AppShell> {
  // Indeks halaman IndexedStack (sesuai dengan tab dari dua set navigasi):
  // 0 Beranda / 1 Kategori / 2 Nonton drama / 3 Papan peringkat / 4 Terbaru / 5 Ikuti drama / 6 Saya.
  // Papan peringkat dan update terbaru hanya ditampilkan di sidebar desktop, navigasi bawah di mobile tidak menyertakannya, tetapi halaman selalu ada di stack.
  static const int _rankTab = 3;
  static const int _updatesTab = 4;
  static const int _followingTabIndex = 5;

  /// Titik lebar: mencapai batas ini gunakan bilah navigasi kiri (desktop), jika tidak gunakan navigasi bawah (mobile).
  /// Lebar mode potret di ponsel (termasuk split screen 1/2 tablet) jauh di bawah nilai ini, perilaku tidak berubah.
  static const double _wideLayoutBreakpoint = 720;

  int _index = 0;
  FollowingTab _followingTab = FollowingTab.continueWatching;

  /// Sidebar desktop dalam keadaan tertutup (hanya menampilkan ikon), diaktifkan oleh tombol di bagian bawah sidebar, hanya berlaku dalam sesi.
  bool _sideNavCollapsed = false;

  /// Node fokus item navigasi: TV 'kembali' harus mengembalikan fokus secara bertahap untuk navigasi.
  /// Buat node berdasarkan indeks halaman (7 halaman), dua set navigasi mengambil tab berdasarkan item masing-masing.
  late final List<FocusNode> _navNodes = List<FocusNode>.generate(
    AppSideNav.entries.length,
    (int i) => FocusNode(debugLabel: 'nav$i'),
  );

  /// Apakah fokus berada pada navigasi. Saat true, informasi stream berhenti diputar (tombol kembali ke navigasi menghentikan pemutaran).
  bool _navHasFocus = false;

  /// Apakah sedang dikendalikan oleh remote/kontrol mouse & keyboard.
  ///
  /// "Kembali secara bertahap" dan "Fokus berhenti di navigasi, pemutaran berhenti" hanya berlaku untuk jenis input ini; di ponsel layar sentuh
  /// Hasilnya harus langsung diberikan ke sistem, jika tidak fokus akan pindah ke navigasi dan pemutaran drama akan dijeda tanpa suara.
  /// Gunakan mode input untuk menentukan bukan ukuran layar: ponsal bisa terhubung ke keyboard / remote, TV juga punya layar sentuh.
  bool get _remoteInput =>
      FocusManager.instance.highlightMode == FocusHighlightMode.traditional;

  @override
  void dispose() {
    FocusManager.instance.removeHighlightModeListener(_onHighlightModeChanged);
    for (final FocusNode node in _navNodes) {
      node.dispose();
    }
    super.dispose();
  }

  void _onHighlightModeChanged(FocusHighlightMode mode) {
    if (mounted) {
      setState(() {});
    }
  }

  void _onNavFocusChange(bool focused) {
    if (focused == _navHasFocus) {
      return;
    }
    setState(() => _navHasFocus = focused);
  }

  /// "Kembali" secara bertahap:
  /// Area konten → Navigasi → Beranda → serahkan ke sistem untuk kembali ke desktop.
  ///
  /// Hanya berlaku untuk remote / keyboard mouse; pengembalian di ponsel sentuh langsung diberikan ke sistem (false),
  /// Jangan pindahkan fokus ke navigasi.
  bool _handleBack() {
    if (!_remoteInput) {
      return false;
    }
    if (!_navHasFocus) {
      _navNodes[_index].requestFocus();
      return true;
    }
    if (_index != 0) {
      _selectTab(0);
      _navNodes[0].requestFocus();
      return true;
    }
    return false;
  }

  @override
  void initState() {
    super.initState();
    // Switch antara layar sentuh dan remote TV harus di-rebuild: kalau tidak, _navHasFocus dari remote sebelumnya tersisa
    // Terus menahan aktif dari feed info, setelah kembali ke layar sentuh masih dalam status jeda.
    FocusManager.instance.addHighlightModeListener(_onHighlightModeChanged);
    // Saat memulai, secara default memeriksa pembaruan: mode diam (gagal/terbaru tidak ada notifikasi, hanya muncul popup jika ada versi baru).
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      // Panduan saluran diutamakan: ini dan pemeriksaan pembaruan dimulai sama-sama bersifat modal, lakukan serial untuk menghindari tumpang tindih dialog ganda.
      await _maybeShowChannelGuide();
      if (!mounted) {
        return;
      }
      if (UpdateService.isSupported) {
        _startupUpdateCheck();
      }
      if (WebDavSyncController.isSupported) {
        _startupAutoSync();
      }
    });
  }

  /// Saat memulai, lakukan sinkronisasi otomatis sekali secara sinkron (setelah provider siap).
  Future<void> _startupAutoSync() async {
    try {
      final WebDavSyncController controller = ref.read(
        webDavSyncProvider.notifier,
      );
      await ref.read(webDavSyncProvider.future);
      if (mounted) {
        controller.checkAutoSync();
      }
    } catch (_) {
      // Gagal inisialisasi sinkron tidak mempengaruhi alur utama.
    }
  }

  /// Panduan pembukaan channel pertama: belum pernah memilih channel secara eksplisit, tidak pernah menunda pop-up versi ini.
  /// Konfirmasi berarti disimpan sesuai kanal yang dipilih (setelah dipilih secara eksplisit tidak akan muncul lagi); jika ditunda/dimatikan, catat versi saat ini,
  /// Tidak muncul ulang jika versi sama, hanya muncul jika versi berikutnya dinaikkan.
  Future<void> _maybeShowChannelGuide() async {
    try {
      final PackageInfo info = await PackageInfo.fromPlatform();
      if (!mounted ||
          !shouldShowUpdateChannelGuide(
            channelChosen: updateChannelChosenNotifier.value,
            postponedVersion: guidePostponedVersion,
            currentVersion: info.version,
          )) {
        return;
      }
      final UpdateChannel? picked = await showUpdateChannelGuide(context);
      if (!mounted) {
        return;
      }
      if (picked != null) {
        await saveUpdateChannel(picked);
        // konsisten dengan pengaturan halaman: hapus check cache channel lama, check startup berikutnya akan diulangi.
        await UpdateService.clearCache();
      } else {
        await saveGuidePostponedVersion(info.version);
      }
    } catch (_) {
      // Plugin tidak terdaftar (lingkungan tes): lewati tanpa pemberitahuan.
    }
  }

  Future<void> _startupUpdateCheck() async {
    try {
      final PackageInfo info = await PackageInfo.fromPlatform();
      if (!mounted) {
        return;
      }
      // Tes kecepatan unduh mirror di background, tidak blokir startup dan cek pembaruan; hasil digunakan untuk sorting unduhan berikutnya.
      unawaited(UpdateMirrorProbe.warmUp(currentVersion: info.version));
      await UpdatePrompt.check(context, currentVersion: info.version, silent: true);
    } catch (_) {
      // Plugin tidak terdaftar (lingkungan tes): lewati tanpa pemberitahuan.
    }
  }

  void _selectTab(int index) {
    if (index == _index) {
      return;
    }
    setState(() => _index = index);
  }

  void _openFollowing(FollowingTab tab) {
    setState(() {
      _index = _followingTabIndex;
      _followingTab = tab;
    });
  }

  void _openCategory() {
    setState(() => _index = 1);
  }

  @override
  Widget build(BuildContext context) {
    final AppColors colors = context.colors;
    final bool isDark = context.isDark;
    // Pertahankan controller sinkronisasi WebDAV: aplikasi langsung mengaitkan pendengar perubahan dan pemeriksaan harian saat boot,
    // Tidak perlu pengguna membuka halaman pengaturan sinkronisasi dulu.
    if (WebDavSyncController.isSupported) {
      ref.watch(webDavSyncProvider);
    }
    final SystemUiOverlayStyle overlayStyle = SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: isDark ? Brightness.light : Brightness.dark,
      statusBarBrightness: isDark ? Brightness.dark : Brightness.light,
      systemNavigationBarColor: colors.navBar,
      systemNavigationBarIconBrightness: isDark
          ? Brightness.light
          : Brightness.dark,
    );

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: overlayStyle,
      child: LayoutBuilder(
        builder: (BuildContext context, BoxConstraints constraints) {
          final bool wide = constraints.maxWidth >= _wideLayoutBreakpoint;
          final Widget content = IndexedStack(
            index: _index,
            children: <Widget>[
              HomeScreen(
                onOpenRankTab: () => _selectTab(_rankTab),
                onOpenUpdatesTab: () => _selectTab(_updatesTab),
              ),
              const CategoryScreen(),
              // Saat fokus di navigasi, pemutusan pemutaran hanya berlaku untuk remote: di bawah sentuh _navHasFocus
              // Mungkin sisa dari remote sebelumnya, tidak bisa menekan aktif untuk nonton drama.
              WatchFeedScreen(
                active: _index == 2 && !(_remoteInput && _navHasFocus),
              ),
              const RankScreen(showBack: false),
              const RecentUpdatesScreen(showBack: false),
              FollowingScreen(
                selectedTab: _followingTab,
                onTabChanged: (FollowingTab tab) =>
                    setState(() => _followingTab = tab),
              ),
              ProfileScreen(
                onOpenFollowing: _openFollowing,
                onOpenCategory: _openCategory,
              ),
            ],
          );

          return PopScope(
            // Tombol kembali dibuat konvergen bertingkat seperti TV, keluar desktop diberikan ke SystemNavigator di bawah.
            canPop: false,
            onPopInvokedWithResult: (bool didPop, Object? result) {
              if (didPop) {
                return;
              }
              if (!_handleBack()) {
                SystemNavigator.pop();
              }
            },
            child: Scaffold(
              backgroundColor: colors.page,
              body: wide
                  ? Stack(
                      children: <Widget>[
                        // Glow memenuhi jendela penuh, latar sidebar kaca di belakang mengambil warna dari lapisan ini;
                        // AmbientGloss masing-masing halaman konten akan menutupi area konten, tidak terpengaruh.
                        const Positioned.fill(child: AmbientGlowBackdrop()),
                        Row(
                          children: <Widget>[
                            AppSideNav(
                              index: _index,
                              onChanged: _selectTab,
                              focusNodes: _navNodes,
                              onNavFocusChange: _onNavFocusChange,
                              collapsed: _sideNavCollapsed,
                              onToggleCollapse: () => setState(
                                () => _sideNavCollapsed = !_sideNavCollapsed,
                              ),
                            ),
                            Expanded(child: content),
                          ],
                        ),
                      ],
                    )
                  : content,
              bottomNavigationBar: wide
                  ? null
                  : AppBottomNav(
                      index: _index,
                      onChanged: _selectTab,
                      focusNodes: _navNodes,
                      onNavFocusChange: _onNavFocusChange,
                    ),
            ),
          );
        },
      ),
    );
  }
}
