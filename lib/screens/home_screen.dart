import 'dart:io' show Platform;
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app_state/tv_prefs.dart';
import '../data/mock_data.dart';
import '../models/drama.dart';
import '../providers/data_providers.dart';
import '../theme/app_colors.dart';
import '../utils/zh_ui.dart';
import '../widgets/ambient_glow.dart';
import '../widgets/app_icon_button.dart';
import '../widgets/carousel_key_handler.dart';
import '../widgets/drama_card.dart';
import '../widgets/page_layout.dart';
import '../widgets/poster_artwork.dart';
import '../widgets/section_header.dart';
import 'drama_detail_screen.dart';
import 'feedback_screen.dart';
import 'rank_screen.dart';
import 'recent_updates_screen.dart';
import 'search_screen.dart';

/// Apakah carousel beranda ditampilkan: jendela lebar desktop disembunyikan (rasio timpang, dan tak ada konten slot promo),
/// Mode remote TV juga disembunyikan (PageView banner akan menguasai setengah layar dan dengan tombol kiri-kanan remote
/// bertabrakan pergerakan fokus); mobile non-remote dipertahankan. Diekstrak jadi fungsi murni agar mudah di-unit-test di host desktop.
bool homeCarouselVisible({required bool isDesktop, required bool tvMode}) =>
    !isDesktop && !tvMode;

class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key, this.onOpenRankTab, this.onOpenUpdatesTab});

  /// Di bawah jendela desktop yang lebar, disuntikkan oleh AppShell: papan peringkat / pembaruan terakhir sudah menjadi tab tingkat satu, klik entri beranda
  /// langsung beralih tab; jendela sempit (navigasi bawah di ponsel) adalah null atau tidak berfungsi, tetap menggunakan push.
  final VoidCallback? onOpenRankTab;
  final VoidCallback? onOpenUpdatesTab;

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen> {
  static const List<String> _tabs = <String>['Rekomendasi', 'Drama Animasi', 'Drama', 'Film'];

  /// Desktop (Windows / macOS / Linux) menggunakan layout jendela lebar: sembunyikan carousel beranda, poster terbatas tinggi 380.
  /// Mobile mempertahankan carousel dan menaikkan tinggi sesuai rasio asli.
  static bool get _isDesktop =>
      Platform.isWindows || Platform.isMacOS || Platform.isLinux;

  int _tabIndex = 0;

  /// Kursor paginasi channel saat ini; string kosong menandakan halaman pertama.
  String _cursor = '';

  /// Jumlah rotasi lokal: hanya digunakan saat server tidak memiliki halaman berikutnya (single page channel / data fallback).
  int _rotation = 0;
  int _bannerIndex = 0;
  late final PageController _bannerController = PageController();

  @override
  void dispose() {
    _bannerController.dispose();
    super.dispose();
  }

  /// Data channel saat ini (termasuk penanda degradasi mock).
  AsyncValue<HomeFeed> get _feedAsync =>
      ref.watch(homeFeedProvider(HomeFeedKey(_tabs[_tabIndex], _cursor)));

  /// Fallback rotasi: ketika server tidak memiliki halaman berikutnya, setidaknya berikan umpan balik visual untuk 'Ganti'.
  List<Drama> _rotated(List<Drama> base) {
    if (_rotation == 0 || base.length < 2) {
      return base;
    }
    final int offset = _rotation % base.length;
    return <Drama>[...base.sublist(offset), ...base.sublist(0, offset)];
  }

  /// "Ganti": mengutamakan konten halaman berikutnya dari server, baru kembali ke rotasi lokal jika tidak ada halaman berikutnya.
  void _shuffleFeed() {
    final HomeFeed? feed = _feedAsync.value;
    if (feed == null) {
      return; // Halaman sebelumnya belum selesai dimuat, hindari penerjemahan halaman bersamaan.
    }
    final String next = feed.hasMore && feed.cursor.isNotEmpty
        ? feed.cursor
        : '';
    if (next != _cursor) {
      // Ada halaman berikutnya → Ganti sekelompok konten; sudah di halaman terakhir → Kembali ke halaman pertama untuk memulai ulang.
      setState(() {
        _cursor = next;
        _rotation = 0;
      });
      return;
    }
    setState(() => _rotation++);
  }

  void _onSearch() {
    openSearch(context);
  }

  /// Titik breakpoint lebar yang sama dengan AppShell: mencapai berarti tata letak desktop (tab halaman tingkat pertama di samping).
  static const double _wideLayoutBreakpoint = 720;

  bool get _wideLayout =>
      MediaQuery.sizeOf(context).width >= _wideLayoutBreakpoint;

  void _openRank() {
    if (_wideLayout && widget.onOpenRankTab != null) {
      widget.onOpenRankTab!();
      return;
    }
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (BuildContext _) => const RankScreen(),
      ),
    );
  }

  void _openUpdates() {
    if (_wideLayout && widget.onOpenUpdatesTab != null) {
      widget.onOpenUpdatesTab!();
      return;
    }
    openRecentUpdates(context);
  }

  void _retry() {
    ref.invalidate(homeFeedProvider(HomeFeedKey(_tabs[_tabIndex], _cursor)));
  }

  @override
  Widget build(BuildContext context) {
    final double horizontal = horizontalPagePadding(context);
    final double contentWidth = pageContentWidth(context);
    final int columns = dramaGridColumns(contentWidth);
    final double cardWidth = (contentWidth - (columns - 1) * 11) / columns;
    final double itemExtent = cardWidth * 4 / 3 + 62;
    final AsyncValue<HomeFeed> feedAsync = _feedAsync;
    // "Ganti" daftar tampilan setelah rotasi; grid rekomendasi dan carousel digunakan bersama, kalau tidak desktop tidak akan bereaksi saat diklik.
    final List<Drama> feed = _rotated(
      feedAsync.value?.items ?? const <Drama>[],
    );
    final HomeFeed? feedValue = feedAsync.value;

    return AmbientGlow(
      child: SafeArea(
        bottom: false,
        child: CustomScrollView(
          slivers: <Widget>[
            SliverToBoxAdapter(
              child: Padding(
                padding: EdgeInsets.fromLTRB(horizontal, 6, horizontal - 8, 0),
                child: _HomeTopBar(
                  selectedIndex: _tabIndex,
                  onSelect: (int index) => setState(() {
                    _tabIndex = index;
                    // Ganti kembali ke halaman pertama kanal untuk menghindari menggunakan kursor dari kanal sebelumnya.
                    _cursor = '';
                    _rotation = 0;
                  }),
                  onSearch: _onSearch,
                  onRank: _openRank,
                ),
              ),
            ),
            if (feedValue != null && feedValue.isFallback)
              SliverToBoxAdapter(
                child: Padding(
                  padding: EdgeInsets.fromLTRB(horizontal, 10, horizontal, 0),
                  child: _FallbackBanner(
                    reason: feedValue.fallbackReason,
                    onRetry: _retry,
                    onFeedback: () =>
                        openFeedback(context, fallbackReason: feedValue.fallbackReason),
                  ),
                ),
              ),
            // Carousel beranda: di ponsel dipertahankan; desktop mode TV remote sementara disembunyikan (jendela lebar
            // Rasio bendera tidak seimbang, dan saat ini tidak ada konten posisi operasi; di TV juga bertentangan dengan tombol remote kiri-kanan).
            // Kode _HeroCarousel dipertahankan, saat restore cukup hapus kondisinya. Cara baca sama dengan halaman pencarian,
            // Saat kembali tab, nilai diambil ulang saat halaman dibangun ulang.
            if (homeCarouselVisible(
              isDesktop: _isDesktop,
              tvMode: tvControlModeNotifier.value,
            ))
              SliverPadding(
                padding: EdgeInsets.fromLTRB(horizontal, 8, horizontal, 0),
                sliver: SliverToBoxAdapter(
                  child: _HeroCarousel(
                    controller: _bannerController,
                    activeIndex: _bannerIndex,
                    banners: feed.take(3).toList(growable: false),
                    onPageChanged: (int index) =>
                        setState(() => _bannerIndex = index),
                  ),
                ),
              ),
            SliverToBoxAdapter(
              child: Padding(
                padding: EdgeInsets.fromLTRB(horizontal, 24, horizontal, 12),
                child: SectionHeader(
                  title: 'Rekomendasi Untukmu',
                  trailing: 'Ganti',
                  trailingIcon: Icons.refresh_rounded,
                  onTrailingTap: _shuffleFeed,
                ),
              ),
            ),
            if (feedAsync.isLoading && feed.isEmpty)
              SliverPadding(
                padding: EdgeInsets.symmetric(horizontal: horizontal),
                sliver: SliverGrid(
                  gridDelegate:
                      SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: columns,
                    mainAxisSpacing: 18,
                    crossAxisSpacing: 11,
                    mainAxisExtent: itemExtent,
                  ),
                  delegate: SliverChildBuilderDelegate(
                    (BuildContext context, int index) =>
                        const _SkeletonCard(),
                    childCount: columns * 2,
                  ),
                ),
              )
            else
              SliverPadding(
                padding: EdgeInsets.symmetric(horizontal: horizontal),
                sliver: SliverGrid(
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: columns,
                    mainAxisSpacing: 18,
                    crossAxisSpacing: 11,
                    mainAxisExtent: itemExtent,
                  ),
                  delegate: SliverChildBuilderDelegate((
                    BuildContext context,
                    int index,
                  ) {
                    final Drama drama = feed[index];
                    return DramaCard(
                      drama: drama,
                      onTap: () => openDramaDetail(context, drama),
                    );
                  }, childCount: feed.length),
                ),
              ),
            SliverToBoxAdapter(
              child: Padding(
                padding: EdgeInsets.fromLTRB(horizontal, 26, horizontal, 12),
                child: SectionHeader(
                  title: 'Pembaruan Terbaru',
                  trailing: 'Lihat Lainnya',
                  onTrailingTap: _openUpdates,
                ),
              ),
            ),
            SliverToBoxAdapter(
              child: SizedBox(
                height: 198,
                child: _RecentUpdatesRow(horizontal: horizontal),
              ),
            ),
            const SliverToBoxAdapter(child: SizedBox(height: 26)),
          ],
        ),
      ),
    );
  }
}

/// Banner info degradasi: saat gagal menarik data nyata menampilkan sebab dan mengizinkan retry.
///
/// Seluruh ketukan adalah retry; "Masukan" di kanan membuka halaman masukan yang membawa alasan fallback, sekali klik mengirim
/// log dan probe jaringan dikirim ke GitHub Issue (aturan yang ditetapkan saat acceptance issue #159).
class _FallbackBanner extends StatelessWidget {
  const _FallbackBanner({
    required this.reason,
    required this.onRetry,
    required this.onFeedback,
  });

  final String reason;
  final VoidCallback onRetry;
  final VoidCallback onFeedback;

  @override
  Widget build(BuildContext context) {
    final AppColors colors = context.colors;
    return Material(
      color: colors.accentSoft,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      child: InkWell(
        onTap: onRetry,
        borderRadius: BorderRadius.circular(10),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(
            children: <Widget>[
              Icon(Icons.cloud_off_rounded, size: 15, color: colors.accentText),
              const SizedBox(width: 7),
              Expanded(
                child: Text(
                  'Data Demo · $reason',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11,
                    height: 1.25,
                    color: colors.accentText,
                  ),
                ),
              ),
              const SizedBox(width: 6),
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: onFeedback,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: Text(
                    'Umpan Balik',
                    style: TextStyle(
                      fontSize: 11,
                      height: 1.25,
                      fontWeight: FontWeight.w600,
                      color: colors.accentText,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Text(
                'Ketuk untuk coba lagi',
                style: TextStyle(
                  fontSize: 11,
                  height: 1.25,
                  fontWeight: FontWeight.w600,
                  color: colors.accentText,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SkeletonCard extends StatelessWidget {
  const _SkeletonCard();

  @override
  Widget build(BuildContext context) {
    final AppColors colors = context.colors;
    final Color base = colors.surfaceMuted;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Expanded(
          child: Container(
            width: double.infinity,
            decoration: BoxDecoration(
              color: base,
              borderRadius: BorderRadius.circular(12),
            ),
          ),
        ),
        const SizedBox(height: 9),
        Container(
          height: 12,
          width: 72,
          decoration: BoxDecoration(
            color: base,
            borderRadius: BorderRadius.circular(4),
          ),
        ),
        const SizedBox(height: 5),
        Container(
          height: 9,
          width: 48,
          decoration: BoxDecoration(
            color: base,
            borderRadius: BorderRadius.circular(4),
          ),
        ),
      ],
    );
  }
}

class _HomeTopBar extends StatelessWidget {
  const _HomeTopBar({
    required this.selectedIndex,
    required this.onSelect,
    required this.onSearch,
    required this.onRank,
  });

  final int selectedIndex;
  final ValueChanged<int> onSelect;
  final VoidCallback onSearch;
  final VoidCallback onRank;

  @override
  Widget build(BuildContext context) {
    // Gaya Melolo: pil pencarian penuh di baris pertama, tab kanal di bawahnya.
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Row(
          children: <Widget>[
            Expanded(child: _SearchPill(onTap: onSearch)),
            AppIconButton(
              icon: Icons.emoji_events_outlined,
              tooltip: 'Peringkat',
              onPressed: onRank,
              size: 38,
              iconSize: 21,
              plain: true,
            ),
          ],
        ),
        const SizedBox(height: 6),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: <Widget>[
              for (int i = 0; i < _HomeScreenState._tabs.length; i++)
                Padding(
                  padding: const EdgeInsets.only(right: 18),
                  child: _TopTab(
                    label: _HomeScreenState._tabs[i],
                    selected: i == selectedIndex,
                    onTap: () => onSelect(i),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 2),
      ],
    );
  }
}

/// Pil pencarian gaya Melolo: bentuk kapsul, ikon dan petunjuk netral,
/// seluruh permukaan bisa diketuk untuk membuka halaman pencarian.
class _SearchPill extends StatelessWidget {
  const _SearchPill({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final AppColors colors = context.colors;
    return Semantics(
      button: true,
      label: 'Cari',
      child: Material(
        color: colors.surfaceMuted,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(21),
          side: BorderSide(color: colors.hairline, width: 0.8),
        ),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(21),
          child: SizedBox(
            height: 42,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(
                children: <Widget>[
                  Icon(
                    Icons.search_rounded,
                    size: 19,
                    color: colors.textTertiary,
                  ),
                  const SizedBox(width: 9),
                  Text(
                    'Cari drama, aktor, atau genre',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13.5,
                      height: 1.2,
                      color: colors.textTertiary,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _TopTab extends StatelessWidget {
  const _TopTab({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final AppColors colors = context.colors;
    return Semantics(
      button: true,
      selected: selected,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 1, vertical: 7),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              AnimatedDefaultTextStyle(
                duration: const Duration(milliseconds: 180),
                curve: Curves.easeOutCubic,
                style: TextStyle(
                  fontSize: selected ? 19 : 14.5,
                  height: 1.25,
                  fontWeight: selected ? FontWeight.w800 : FontWeight.w500,
                  color: selected ? colors.textPrimary : colors.textSecondary,
                  letterSpacing: 0.1,
                ),
                child: Text(label),
              ),
              const SizedBox(height: 4),
              AnimatedContainer(
                duration: const Duration(milliseconds: 180),
                curve: Curves.easeOutCubic,
                width: selected ? 16 : 0,
                height: 3,
                decoration: BoxDecoration(
                  color: colors.brand,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _HeroCarousel extends StatelessWidget {
  const _HeroCarousel({
    required this.controller,
    required this.activeIndex,
    required this.banners,
    required this.onPageChanged,
  });

  final PageController controller;
  final int activeIndex;
  final List<Drama> banners;
  final ValueChanged<int> onPageChanged;

  @override
  Widget build(BuildContext context) {
    final AppColors colors = context.colors;
    if (banners.isEmpty) {
      return const SizedBox(height: 0);
    }
    final bool desktop = _HomeScreenState._isDesktop;
    return ClipRRect(
      borderRadius: BorderRadius.circular(18),
      child: LayoutBuilder(
        builder: (BuildContext context, BoxConstraints constraints) {
          // Mobile mempertahankan rasio 1.30 mode potret; desktop menggunakan rasio yang sama tetapi dibatasi tinggi 380: jendela yang lebih lebar
          // Tidak lagi memanjang secara linear (1.30 pada lebar 900+ akan mencapai 700px), jendela sempit otomatis kembali ke
          // Aspek rasio asli, tidak akan tumpah ke judul bawah pada lebar apa pun.
          final double height = math.min(constraints.maxWidth / 1.30, 380);
          return SizedBox(
            height: desktop ? height : constraints.maxWidth / 1.30,
            child: Stack(
          fit: StackFit.expand,
          children: <Widget>[
            CarouselKeyHandler(
              controller: controller,
              count: banners.length,
              child: PageView.builder(
                controller: controller,
                itemCount: banners.length,
                onPageChanged: onPageChanged,
                itemBuilder: (BuildContext context, int index) {
                  return _HeroPage(drama: banners[index]);
                },
              ),
            ),
            Positioned(
              left: 0,
              right: 0,
              bottom: 10,
              child: IgnorePointer(
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: <Widget>[
                    for (int i = 0; i < banners.length; i++)
                      AnimatedContainer(
                        duration: const Duration(milliseconds: 220),
                        curve: Curves.easeOutCubic,
                        margin: const EdgeInsets.symmetric(horizontal: 2.5),
                        width: i == activeIndex ? 14 : 5,
                        height: 5,
                        decoration: BoxDecoration(
                          color: i == activeIndex
                              ? colors.brand
                              : Colors.white.withValues(alpha: 0.38),
                          borderRadius: BorderRadius.circular(3),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
      );
    },
      ),
    );
  }
}

class _HeroPage extends StatelessWidget {
  const _HeroPage({required this.drama});

  final Drama drama;

  String get _stackedTitle {
    if (drama.title.length <= 2) {
      return drama.title;
    }
    final int middle = (drama.title.length / 2).ceil();
    return '${drama.title.substring(0, middle)}\n'
        '${drama.title.substring(middle)}';
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: <Widget>[
        PosterArtwork(drama: drama, variant: PosterVariant.full),
        DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.bottomLeft,
              end: Alignment.topRight,
              colors: <Color>[
                Colors.black.withValues(alpha: 0.82),
                Colors.black.withValues(alpha: 0.30),
                Colors.transparent,
              ],
              stops: const <double>[0, 0.48, 1],
            ),
          ),
        ),
        Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: () => openDramaDetail(context, drama),
            splashColor: Colors.white.withValues(alpha: 0.08),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 18, 18, 26),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.end,
            children: <Widget>[
              Text(
                _stackedTitle,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 30,
                  height: 1.12,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 3,
                  color: Colors.white,
                  fontFamilyFallback: const <String>[
                    'Songti SC',
                    'STSong',
                    'Noto Serif CJK SC',
                    'serif',
                  ],
                  shadows: <Shadow>[
                    Shadow(
                      color: Colors.black.withValues(alpha: 0.35),
                      blurRadius: 14,
                      offset: const Offset(0, 4),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              Row(
                children: <Widget>[
                  if (drama.rating > 0) ...<Widget>[
                    Text(
                      drama.ratingLabel,
                      style: const TextStyle(
                        fontSize: 11.5,
                        height: 1.2,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFFFFB199),
                      ),
                    ),
                    _Dot(),
                  ],
                  if (drama.viewers.isNotEmpty) ...<Widget>[
                    Text(
                      '${drama.viewers} pengikut',
                      style: TextStyle(
                        fontSize: 11.5,
                        height: 1.2,
                        color: Colors.white.withValues(alpha: 0.78),
                      ),
                    ),
                    _Dot(),
                  ],
                  // Saat jumlah episode hilang (0) dari sumber, sembunyikan untuk menghindari '0 episode'.
                  if (drama.episodes > 0)
                    Text(
                      'Total ${drama.episodes} episode',
                      style: TextStyle(
                        fontSize: 11.5,
                        height: 1.2,
                        color: Colors.white.withValues(alpha: 0.78),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 14),
              // Ajakan menonton gaya Melolo: pil oranye dengan ikon putar,
              // langsung membuka halaman detail drama.
              _WatchNowButton(onTap: () => openDramaDetail(context, drama)),
            ],
          ),
        ),
      ],
    );
  }
}

/// Tombol ajakan menonton di carousel: pil gradien oranye, teks putih tebal.
class _WatchNowButton extends StatelessWidget {
  const _WatchNowButton({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final AppColors colors = context.colors;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(18),
        child: Container(
          height: 36,
          padding: const EdgeInsets.symmetric(horizontal: 18),
          decoration: BoxDecoration(
            gradient: LinearGradient(
              colors: <Color>[colors.brandBright, colors.brandStrong],
              begin: Alignment.centerLeft,
              end: Alignment.centerRight,
            ),
            borderRadius: BorderRadius.circular(18),
            boxShadow: <BoxShadow>[
              BoxShadow(
                color: colors.brand.withValues(alpha: 0.35),
                blurRadius: 12,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          child: const Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Icon(Icons.play_arrow_rounded, size: 20, color: Colors.white),
              SizedBox(width: 4),
              Text(
                'Tonton Sekarang',
                style: TextStyle(
                  fontSize: 13,
                  height: 1.2,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.2,
                  color: Colors.white,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Dot extends StatelessWidget {
  const _Dot();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 3,
      height: 3,
      margin: const EdgeInsets.symmetric(horizontal: 7),
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: Colors.white.withValues(alpha: 0.40),
      ),
    );
  }
}

class _UpdateCard extends StatelessWidget {
  const _UpdateCard({required this.drama, required this.onTap});

  final Drama drama;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final AppColors colors = context.colors;
    return SizedBox(
      width: 116,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            SizedBox(
              height: 148,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: Stack(
                  fit: StackFit.expand,
                  children: <Widget>[
                    PosterArtwork(drama: drama),
                    // Saat jumlah episode hilang (0) dari sumber, sembunyikan ikon.
                    if (drama.episodes > 0)
                      Positioned(
                        left: 7,
                        bottom: 7,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 5,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: 0.52),
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: Text(
                            'Total ${drama.episodes} episode',
                            style: TextStyle(
                              fontSize: 8.5,
                              height: 1.1,
                              color: Colors.white.withValues(alpha: 0.92),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 7),
            Text(
              drama.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12.5,
                height: 1.3,
                fontWeight: FontWeight.w600,
                color: colors.textPrimary,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              '${zhUi(drama.category)} · ${drama.ratingLabel}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 10.5,
                height: 1.25,
                color: colors.textTertiary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}


/// Geser horizontal Rilis Terbaru: data nyata newReleases, gagal memuat fallback mock transisi.
class _RecentUpdatesRow extends ConsumerWidget {
  const _RecentUpdatesRow({required this.horizontal});

  final double horizontal;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AsyncValue<List<Drama>> async =
        ref.watch(newReleasesProvider(''));
    final List<Drama> items =
        async.value ?? mockRecentUpdates;
    return ListView.separated(
      scrollDirection: Axis.horizontal,
      padding: EdgeInsets.symmetric(horizontal: horizontal),
      itemCount: items.length,
      separatorBuilder: (BuildContext _, int _) => const SizedBox(width: 11),
      itemBuilder: (BuildContext context, int index) {
        final Drama drama = items[index];
        return _UpdateCard(
          drama: drama,
          onTap: () => openDramaDetail(context, drama),
        );
      },
    );
  }
}
