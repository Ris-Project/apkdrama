import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/local/watch_store.dart';
import '../data/mock_data.dart';
import '../data/recommend_rotation.dart';
import '../data/remote/openhongguo_service.dart';
import '../models/drama.dart';
import '../models/playback.dart';
import '../providers/download_providers.dart';
import '../models/series_detail.dart';
import '../providers/data_providers.dart';
import '../providers/watch_providers.dart';
import '../services/drama_share.dart';
import '../theme/detail_palette.dart';
import '../utils/zh_ui.dart';
import '../widgets/app_pill_button.dart';
import '../widgets/auto_translate_text.dart';
import '../widgets/drama_detail_desktop_body.dart';
import '../widgets/page_layout.dart';
import '../widgets/poster_artwork.dart';
import '../widgets/section_header.dart';
import '../utils/copy_title.dart';
import '../widgets/underline_tabs.dart';
import 'placeholder_screen.dart';
import 'player_screen.dart';

Future<void> openDramaDetail(BuildContext context, Drama drama) {
  return Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (BuildContext _) => DramaDetailScreen(drama: drama),
    ),
  );
}

class DramaDetailScreen extends ConsumerStatefulWidget {
  const DramaDetailScreen({super.key, required this.drama});

  final Drama drama;

  @override
  ConsumerState<DramaDetailScreen> createState() => _DramaDetailScreenState();
}

class _DramaDetailScreenState extends ConsumerState<DramaDetailScreen> {
  int _tabIndex = 0;
  int? _selectedEpisode;

  /// Saat musim tidak dipilih secara manual, ikuti catatan tontonan terakhir, jika tidak ada gunakan musim default dari halaman detail.
  int _seasonIndex = -1;

  /// Status "tunggu episode" sebelum pemutaran: saat halaman detail baru dibuka dan episode belum tersedia, klik putar terlebih dahulu untuk menunggu
  /// Kembali ke halaman pemutaran dari episode, tombol dinonaktifkan untuk mencegah permintaan ganda dan kesalahan 'belum tayang'.
  bool _preparingPlayback = false;

  void _selectSeason(int index) {
    if (index == _seasonIndex) {
      return;
    }
    setState(() {
      _seasonIndex = index;
      // biarkan musim baru menggunakan riwayat menontonnya sendiri.
      _selectedEpisode = null;
    });
  }

  void _retryDetail() {
    ref.invalidate(seriesDetailProvider(widget.drama.id));
  }

  @override
  Widget build(BuildContext context) {
    // Agregasi detail (data lengkap + musim ganda + rekomendasi terkait); saat memuat/gagal, gunakan drama yang diterima,
    // Halaman selalu memiliki konten untuk ditonton, tidak ada layar kosong atau putih.
    final AsyncValue<SeriesDetailData> detailAsync =
        ref.watch(seriesDetailProvider(widget.drama.id));
    final SeriesDetailData? detail = detailAsync.value;
    final Drama drama = detail?.drama ?? widget.drama;

    final List<SeasonInfo> seasons = detail?.seasons ?? const <SeasonInfo>[];
    final bool showSeasons =
        detail != null && detail.isMultiSeason && seasons.isNotEmpty;
    final history = ref.watch(historyProvider).value ?? const <WatchSnapshot>[];
    int seasonIndex = _seasonIndex;
    if (showSeasons && (seasonIndex < 0 || seasonIndex >= seasons.length)) {
      final latest = history.where(
        (entry) => seasons.any((season) => season.seriesId == entry.seriesId),
      ).firstOrNull;
      seasonIndex = latest == null
          ? seasons.indexOf(detail.currentSeason ?? seasons.first)
          : seasons.indexWhere((season) => season.seriesId == latest.seriesId);
    }

    // Episode asli: drama multi-musim diambil berdasarkan seriesId musim yang dipilih, untuk kasus lain gunakan id drama;
    // Gagal muat fallback ke nomor episode drama itu sendiri.
    final String episodesSeriesId =
        showSeasons ? seasons[seasonIndex].seriesId : drama.id;
    final AsyncValue<List<EpisodeInfo>> episodesAsync =
        ref.watch(episodesProvider(episodesSeriesId));
    final seen = history.where((entry) => entry.seriesId == episodesSeriesId).firstOrNull;
    final episodeCount = showSeasons ? seasons[seasonIndex].episodeCount : drama.episodes;
    final int episode = _selectedEpisode ??
        (seen != null && seen.lastEpisodeNumber >= 1 &&
                seen.lastEpisodeNumber <= episodeCount ? seen.lastEpisodeNumber : 1);
    // Status koleksi berbagi store yang sama dengan halaman menonton drama, statusnya terhubung secara alami.
    final bool isFavorite = ref.watch(isFavoriteProvider(drama.id));
    final double screenWidth = MediaQuery.sizeOf(context).width;
    final bool isWide = screenWidth >= 840;
    // Tekan nomor episode untuk memutar berbagi dengan mainkan sekarang; setelah kembali, hapus pilihan sementara,
    // Kembalikan musim dan episode ke tampilan default.
    Future<void> playAt(int targetEpisode) async {
      if (_preparingPlayback) {
        return; // Selama menunggu episode berikutnya, klik ganda hanya bersekali.
      }
      setState(() => _preparingPlayback = true);
      try {
        // baru masuk detail dan langsung play, episode mungkin belum ready (nomor di list card juga bisa
        // 0) . Langsung ke halaman pemutaran akan menyebabkan 'belum tayang' saat server belum memberikan episode; di sini pertama-tama
        // Tunggu langkah ini selesai, sama dengan lazy loading sebelum pemutaran.
        final List<EpisodeInfo> ready;
        try {
          ready = await ref.read(episodesProvider(episodesSeriesId).future);
        } catch (error) {
          // Gagal harus membatalkan cache, jika tidak, saat next play langsung mendapatkan kesalahan yang sama.
          ref.invalidate(episodesProvider(episodesSeriesId));
          if (context.mounted) {
            ScaffoldMessenger.of(context)
              ..hideCurrentSnackBar()
              ..showSnackBar(
                SnackBar(
                  content: Text(
                    error is ApiException
                        ? error.userMessage
                        : 'Gagal memuat episode, silakan coba lagi',
                  ),
                ),
              );
          }
          return;
        }
        if (ready.isEmpty) {
          if (context.mounted) {
            ScaffoldMessenger.of(context)
              ..hideCurrentSnackBar()
              ..showSnackBar(
                SnackBar(
                  content: Text(
                    showSeasons ? 'Musim ini belum tayang, segera hadir' : 'Drama ini belum tayang, segera hadir',
                  ),
                ),
              );
          }
          return;
        }
        if (!context.mounted) {
          return;
        }
        await openPlayer(
          context,
          dramaForSeason(
            drama,
            showSeasons ? seasons[seasonIndex] : null,
          ),
          episodeNumber: targetEpisode,
          // Daftar episode sudah didapat, lewati fallback yang belum tayang dari drama.episodes,
          // Agar nomor episode pada kartu tidak 0 tidak secara salah dicegah.
          assumePlayable: true,
        );
        if (mounted) {
          setState(() {
            _selectedEpisode = null;
            _seasonIndex = -1;
          });
        }
      } finally {
        if (mounted) {
          setState(() => _preparingPlayback = false);
        }
      }
    }
    final double horizontal = isWide
        ? 28
        : (horizontalPagePadding(context) < 20
              ? 20
              : horizontalPagePadding(context));
    // Slot rekomendasi: sebelum data agregasi siap, gunakan mock lokal sebagai transisi, setelah siap ganti dengan rekomendasi nyata.
    // Rekomendasi anonim adalah leaderboard umum, judul pakai 'drama lainnya' dari server bukan 'rekomendasi terkait';
    // Setelah tipe diselaraskan, bisa berupa 'lebih banyak drama animasi / lebih banyak film', kosong dan disembunyikan jika tidak ada konten tipe yang sama.
    final List<Drama> related = detail?.recommend ?? _related;
    final String recommendTitle = detail?.recommendTitle == null
        ? 'Rekomendasi Terkait'
        : zhUi(detail!.recommendTitle);

    // halaman detail mengikuti tema terang/gelap global: tidak lagi memaksa mode gelap, warna menggunakan DetailPalette yang konsisten.
    final DetailPalette palette = DetailPalette.of(context);
    final bool isDark = palette.isDark;
    return AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle(
          statusBarColor: Colors.transparent,
          statusBarIconBrightness: isDark ? Brightness.light : Brightness.dark,
          statusBarBrightness: isDark ? Brightness.dark : Brightness.light,
          systemNavigationBarColor: palette.background,
          systemNavigationBarIconBrightness:
              isDark ? Brightness.light : Brightness.dark,
        ),
        child: Scaffold(
          backgroundColor: palette.background,
          body: Stack(
            children: <Widget>[
              Positioned(
                top: -180,
                left: -80,
                right: -80,
                height: 420,
                child: IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: RadialGradient(
                        colors: <Color>[
                          drama.coverColors[1].withValues(alpha: 0.24),
                          drama.coverColors[1].withValues(alpha: 0),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              SafeArea(
                bottom: false,
                child: Column(
                  children: <Widget>[
                    _DetailTopBar(
                      drama: drama,
                      isFavorite: isFavorite,
                      onToggleFavorite: () => ref
                          .read(favoritesProvider.notifier)
                          .toggleFavorite(snapshotFromDrama(drama)),
                    ),
                    Expanded(
                      child: SingleChildScrollView(
                        padding: EdgeInsets.fromLTRB(
                          horizontal,
                          8,
                          horizontal,
                          22 + MediaQuery.paddingOf(context).bottom,
                        ),
                        child: Center(
                          child: ConstrainedBox(
                            constraints: BoxConstraints(
                              maxWidth: isWide ? 1200 : double.infinity,
                            ),
                            child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            if (isWide) ...<Widget>[
                              if (detailAsync.hasError) ...<Widget>[
                                _DetailErrorRow(onRetry: _retryDetail),
                                const SizedBox(height: 12),
                              ],
                              DramaDetailDesktopBody(
                                drama: drama,
                                isFavorite: isFavorite,
                                onToggleFavorite: () => ref
                                    .read(favoritesProvider.notifier)
                                    .toggleFavorite(snapshotFromDrama(drama)),
                                episodes: episodesAsync.value,
                                isLoadingEpisodes: episodesAsync.isLoading,
                                fallbackEpisodes: showSeasons
                                    ? seasons[seasonIndex].episodeCount
                                    : drama.episodes,
                                selectedEpisode: episode,
                                // Klik nomor episode langsung memilih dan memutar, menghemat klik lagi tombol 'Putar Sekarang'.
                                onSelectEpisode: (int ep) {
                                  setState(() => _selectedEpisode = ep);
                                  playAt(ep);
                                },
                                onDownloadEpisode: (EpisodeInfo ep) {
                                  ref
                                      .read(downloadManagerProvider)
                                      .enqueue(drama, ep);
                                  ScaffoldMessenger.of(context)
                                    ..hideCurrentSnackBar()
                                    ..showSnackBar(
                                      SnackBar(
                                        content:
                                            Text('Ditambahkan ke unduhan: Episode ${ep.number}'),
                                      ),
                                    );
                                },
                                seasons: showSeasons
                                    ? seasons
                                    : const <SeasonInfo>[],
                                selectedSeasonIndex: seasonIndex,
                                onSelectSeason: _selectSeason,
                                isPreparingPlayback: _preparingPlayback,
                                onPlay: () => playAt(episode),
                              ),
                            ] else ...<Widget>[
                              _DetailHead(drama: drama),
                              const SizedBox(height: 16),
                              AutoTranslateText(
                                drama.description,
                                maxLines: 3,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 12.5,
                                  height: 1.7,
                                  color: palette.textSecondary,
                                ),
                              ),
                              const SizedBox(height: 18),
                              if (detailAsync.hasError) ...<Widget>[
                                _DetailErrorRow(onRetry: _retryDetail),
                                const SizedBox(height: 12),
                              ],
                              UnderlineTabs(
                                labels: const <String>['Pilih Episode', 'Detail'],
                                selectedIndex: _tabIndex,
                                dense: true,
                                showDivider: false,
                                onChanged: (int index) =>
                                    setState(() => _tabIndex = index),
                              ),
                              const SizedBox(height: 14),
                              if (_tabIndex == 0)
                                _EpisodeSection(
                                  drama: drama,
                                  episodes: episodesAsync.value,
                                  isLoading: episodesAsync.isLoading,
                                  selectedEpisode: episode,
                                  // Klik nomor episode langsung memilih dan memutar, menghemat klik lagi tombol 'Putar Sekarang'.
                                  onSelect: (int episode) {
                                    setState(() => _selectedEpisode = episode);
                                    playAt(episode);
                                  },
                                  // Saat beralih musim dan memilih area episode: dalam satu area, pilih musim dulu, lalu pilih episode.
                                  seasons: showSeasons
                                      ? seasons
                                      : const <SeasonInfo>[],
                                  selectedSeasonIndex: seasonIndex,
                                  onSelectSeason: _selectSeason,
                                  // Gagal mengambil episode/belum ada respons, gunakan jumlah episode musim saat ini sebagai placeholder,
                                  // Tidak bisa kembali ke total jumlah episode seluruh drama (jumlah episode setiap musim berbeda).
                                  fallbackEpisodes: showSeasons
                                      ? seasons[seasonIndex].episodeCount
                                      : drama.episodes,
                                  isPreparingPlayback: _preparingPlayback,
                                  onPlay: () => playAt(episode),
                                )
                              else
                                // Jumlah episode di detail harus sesuai dengan musim yang dipilih saat ini,
                                // Tidak bisa terus menampilkan total jumlah episode seluruh drama.
                                _SynopsisSection(
                                  drama: dramaForSeason(
                                    drama,
                                    showSeasons ? seasons[seasonIndex] : null,
                                  ),
                                  payType: detail?.payType ?? 0,
                                ),
                            ],
                            if (related.isNotEmpty) ...<Widget>[
                              const SizedBox(height: 26),
                              SectionHeader(
                                title: recommendTitle,
                                trailing: 'Lihat Lainnya',
                                onTrailingTap: () => openPlaceholder(
                                  context,
                                  title: recommendTitle,
                                  icon: Icons.movie_filter_outlined,
                                  message: 'Drama seru sejenis sedang disiapkan',
                                ),
                              ),
                              const SizedBox(height: 12),
                              SizedBox(
                                height: 198,
                                child: ListView.separated(
                                  scrollDirection: Axis.horizontal,
                                  itemCount: related.length,
                                  separatorBuilder: (BuildContext _, int _) =>
                                      const SizedBox(width: 11),
                                  itemBuilder: (BuildContext context, int index) {
                                    final Drama item = related[index];
                                    return _RelatedCard(
                                      drama: item,
                                      onTap: () =>
                                          openDramaDetail(context, item),
                                    );
                                  },
                                ),
                              ),
                            ],
                          ],
                        ),
                          ),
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

  /// Daftar transisi untuk posisi rekomendasi saat data agregasi belum siap (sedang dimuat/gagal).
  /// Juga memutar berdasarkan drama saat ini, jika tidak, semua drama akan menampilkan grup kartu mock yang sama saat loading.
  List<Drama> get _related {
    final List<Drama> pool = mockDramas
        .where((Drama item) => item.id != widget.drama.id)
        .toList(growable: false);
    return rotateFrom(pool, widget.drama.id).take(6).toList(growable: false);
  }
}

class _SeasonRow extends StatefulWidget {
  const _SeasonRow({
    required this.seasons,
    required this.selectedIndex,
    required this.onSelect,
  });

  final List<SeasonInfo> seasons;
  final int selectedIndex;
  final ValueChanged<int> onSelect;

  @override
  State<_SeasonRow> createState() => _SeasonRowState();
}

class _SeasonRowState extends State<_SeasonRow> {
  final ScrollController _controller = ScrollController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Roda desktop default tidak berfungsi pada daftar horizontal: ubah inkremental roda vertikal menjadi scroll horizontal.
    return Listener(
      onPointerSignal: (PointerSignalEvent event) {
        if (event is! PointerScrollEvent || !_controller.hasClients) {
          return;
        }
        final double target = (_controller.position.pixels +
                event.scrollDelta.dy)
            .clamp(0.0, _controller.position.maxScrollExtent);
        _controller.jumpTo(target);
      },
      child: SizedBox(
      key: const Key('detail-season-row'),
      height: 34,
      child: ListView.separated(
        controller: _controller,
        scrollDirection: Axis.horizontal,
        itemCount: widget.seasons.length,
        separatorBuilder: (BuildContext _, int _) => const SizedBox(width: 8),
        itemBuilder: (BuildContext context, int index) {
          final SeasonInfo season = widget.seasons[index];
          final bool selected = index == widget.selectedIndex;
          final DetailPalette palette = DetailPalette.of(context);
          return Semantics(
            button: true,
            selected: selected,
            child: Material(
              color: selected
                  ? palette.chipSelectedBg
                  : palette.surfaceMuted,
              borderRadius: BorderRadius.circular(10),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: () => widget.onSelect(index),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  child: Center(
                    child: Text(
                      // Judul musim bawaan server (mis. 第一季) ditampilkan
                      // sebagai 'Musim N' agar tidak ada teks China di UI.
                      episodeUi(season.title),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12.5,
                        height: 1.1,
                        fontWeight: selected
                            ? FontWeight.w700
                            : FontWeight.w500,
                        color: selected
                            ? palette.chipSelectedFg
                            : palette.textSecondary,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      ),
      ),
    );
  }
}

/// Info teks kecil saat gagal menarik data agregat; konten utama tetap ditampilkan, ketuk untuk retry.
class _DetailErrorRow extends StatelessWidget {
  const _DetailErrorRow({required this.onRetry});

  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final DetailPalette palette = DetailPalette.of(context);
    return Material(
      color: palette.surfaceMuted,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: BorderSide(color: palette.hairline, width: 0.8),
      ),
      child: InkWell(
        onTap: onRetry,
        borderRadius: BorderRadius.circular(10),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
          child: Row(
            children: <Widget>[
              Icon(
                Icons.cloud_off_rounded,
                size: 14,
                color: palette.textTertiary,
              ),
              const SizedBox(width: 7),
              Expanded(
                child: Text(
                  'Gagal memuat info lengkap, ketuk untuk coba lagi',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11,
                    height: 1.25,
                    color: palette.textSecondary,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DetailTopBar extends StatelessWidget {
  const _DetailTopBar({
    required this.drama,
    required this.isFavorite,
    required this.onToggleFavorite,
  });

  final Drama drama;

  /// Status koleksi: ikon berubah sesuai status (isi terang / kosong).
  final bool isFavorite;
  final VoidCallback onToggleFavorite;

  @override
  Widget build(BuildContext context) {
    final DetailPalette palette = DetailPalette.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 2, 8, 0),
      child: Row(
        children: <Widget>[
          IconButton(
            tooltip: 'Kembali',
            onPressed: () => Navigator.of(context).maybePop(),
            icon: Icon(
              Icons.arrow_back_ios_new_rounded,
              size: 19,
              color: palette.icon,
            ),
            constraints: const BoxConstraints.tightFor(width: 44, height: 44),
          ),
          const Spacer(),
          IconButton(
            tooltip: isFavorite ? 'Hapus Favorit' : 'Favorit',
            onPressed: onToggleFavorite,
            icon: Icon(
              isFavorite
                  ? Icons.star_rounded
                  : Icons.star_outline_rounded,
              size: 22,
              color: isFavorite ? palette.accentBright : palette.icon,
            ),
            constraints: const BoxConstraints.tightFor(width: 44, height: 44),
          ),
          IconButton(
            tooltip: 'Bagikan',
            onPressed: () => DramaShare.share(context, drama.title),
            icon: Icon(
              Icons.ios_share_rounded,
              size: 20,
              color: palette.icon,
            ),
            constraints: const BoxConstraints.tightFor(width: 44, height: 44),
          ),
        ],
      ),
    );
  }
}

class _DetailHead extends StatelessWidget {
  const _DetailHead({required this.drama});

  final Drama drama;

  @override
  Widget build(BuildContext context) {
    final DetailPalette palette = DetailPalette.of(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Container(
          width: 112,
          height: 150,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: palette.posterBorder,
              width: 0.8,
            ),
            boxShadow: <BoxShadow>[
              BoxShadow(
                color: palette.posterShadow,
                blurRadius: 18,
                offset: const Offset(0, 8),
              ),
            ],
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: PosterArtwork(drama: drama, variant: PosterVariant.full),
          ),
        ),
        const SizedBox(width: 15),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              // Ketuk judul = salin ke clipboard (global "salin judul").
              GestureDetector(
                onTap: () => copyTitle(drama.title),
                child: AutoTranslateText(
                  drama.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 22,
                    height: 1.25,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.2,
                    color: palette.textPrimary,
                  ),
                ),
              ),
              const SizedBox(height: 7),
              Text(
                drama.tags.map(zhUi).join(' · '),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11.5,
                  height: 1.2,
                  color: palette.textTertiary,
                ),
              ),
              const SizedBox(height: 20),
              Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                runSpacing: 4,
                children: <Widget>[
                  // Tidak ada peringkat data sebenarnya / disembunyikan saat menonton, untuk menghindari '0.0 poin Sedang ditonton'.
                  if (drama.rating > 0)
                    Text(
                      drama.ratingLabel,
                      style: TextStyle(
                        fontSize: 12.5,
                        height: 1.2,
                        fontWeight: FontWeight.w700,
                        color: palette.accent,
                      ),
                    ),
                  if (drama.viewers.isNotEmpty)
                    Text(
                      '${drama.viewers} pengikut',
                      style: TextStyle(
                        fontSize: 11.5,
                        height: 1.2,
                        color: palette.textSecondary,
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 5),
              Text(
                '${zhUi(drama.category)} · Total ${drama.episodes} episode · ${zhUi(drama.kind)}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11.5,
                  height: 1.2,
                  color: palette.textTertiary,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Area pilih episode: chip ganti musim + grid nomor episode + putar sekarang.
///
/// Pergantian musim digabung ke sini (dulu baris terpisah di atas tab), pengguna tidak perlu "pilih musim dulu, baru ke bawah
/// nomor episode". Saat episode banyak, default hanya merender [_initialLimit] episode pertama, bawah memberi "Buka semua",
/// Menyeimbangkan panjang scroll dan biaya render first screen.
class _EpisodeSection extends StatefulWidget {
  const _EpisodeSection({
    required this.drama,
    required this.episodes,
    required this.isLoading,
    required this.selectedEpisode,
    required this.onSelect,
    required this.onPlay,
    required this.fallbackEpisodes,
    this.isPreparingPlayback = false,
    this.seasons = const <SeasonInfo>[],
    this.selectedSeasonIndex = 0,
    this.onSelectSeason,
  });

  /// Drama terkait: Saat mengunduh dengan menahan nomor episode, gunakan drama id dan nama drama untuk membuat tugas unduhan.
  final Drama drama;

  /// Daftar episode yang sebenarnya; null berarti masih loading (saat ini digunakan [fallbackEpisodes] sebagai placeholder).
  final List<EpisodeInfo>? episodes;
  final bool isLoading;
  final int selectedEpisode;
  final ValueChanged<int> onSelect;
  final VoidCallback onPlay;

  /// Placeholder untuk jumlah episode saat daftar episode tidak tersedia (ambil jumlah episode dari musim saat ini untuk drama multi-musim).
  final int fallbackEpisodes;

  /// Sedang menunggu episode dimuat: tombol putar dinonaktifkan dan teks diubah, untuk menghindari klik berulang dan kesalahan 'belum tayang'.
  final bool isPreparingPlayback;

  /// Daftar musim drama multi-musim; kosong jika kurang dari dua musim, tidak menampilkan bar musim.
  final List<SeasonInfo> seasons;
  final int selectedSeasonIndex;
  final ValueChanged<int>? onSelectSeason;

  @override
  State<_EpisodeSection> createState() => _EpisodeSectionState();
}

class _EpisodeSectionState extends State<_EpisodeSection> {
  /// Secara default hanya menampilkan 20 episode pertama; lebih banyak dapat diakses melalui 'Lihat Semua' atau pemilihan episode di halaman pemutaran.
  static const int _initialLimit = 20;

  bool _expanded = false;

  /// Node fokus tombol episode pertama.
  ///
  /// Setelah pergantian musim, daftar dirender ulang sebagai pohon baru, tetapi fokus remote tetap di chip baris musim sebelumnya.
  /// Tombol arah ke bawah tidak berfungsi (frame pertama daftar baru belum tercakup dalam iterasi). Di sini setelah pergantian musim, fokus langsung diserahkan
  /// Episode pertama di daftar baru, pengguna bisa memilih berikutnya dengan tombol OK.
  final FocusNode _firstEpisodeFocus = FocusNode(debugLabel: 'episode.first');

  /// mode pemilihan "Unduh massal": nomor episode berubah menjadi centang, tombol konfirmasi di bagian bawah secara masuk antrian.
  bool _downloadSelectMode = false;
  final Set<int> _downloadSelected = <int>{};

  @override
  void dispose() {
    _firstEpisodeFocus.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant _EpisodeSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.selectedSeasonIndex != widget.selectedSeasonIndex) {
      _expanded = false; // Ganti musim kembali ke kondisi terlipat, agar tidak langsung memenuhi ratusan tombol saat pertama masuk
      // Saat berpindah musim, hapus centang batch: nomor episode direset ke 1 per musim, tetap pilih episode dengan nomor yang sama di musim baru.
      _downloadSelectMode = false;
      _downloadSelected.clear();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _playableAt(0)) {
          _firstEpisodeFocus.requestFocus();
        }
      });
    }
  }

  /// Server menandai episode dengan disable_play tidak dapat diputar; daftar episode belum siap dianggap dapat diputar.
  bool _playableAt(int index) {
    final List<EpisodeInfo>? episodes = widget.episodes;
    if (episodes == null || index >= episodes.length) {
      return true;
    }
    return episodes[index].playable;
  }

  /// Tekan lama nomor episode: tambahkan episode ini ke antrian unduhan.
  void _downloadAt(BuildContext context, int index) {
    final List<EpisodeInfo>? episodes = widget.episodes;
    if (episodes == null || index >= episodes.length) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Info episode belum siap, coba lagi nanti')),
      );
      return;
    }
    final EpisodeInfo episode = episodes[index];
    if (!episode.playable) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Episode ini belum bisa diunduh')),
      );
      return;
    }
    final DownloadManager manager =
        ProviderScope.containerOf(context).read(downloadManagerProvider);
    manager.enqueue(widget.drama, episode);
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text('Ditambahkan ke unduhan: Episode ${episode.number}')));
  }

  /// Unduh SEMUA episode sekaligus (satu klik langsung membawa semua):
  /// semua episode yang bisa diputar langsung masuk antrean unduhan,
  /// tanpa perlu memilih satu per satu lewat mode unduh massal.
  void _downloadAllEpisodes(BuildContext context) {
    final List<EpisodeInfo>? episodes = widget.episodes;
    if (episodes == null || episodes.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Info episode belum siap, coba lagi nanti')),
      );
      return;
    }
    final DownloadManager manager =
        ProviderScope.containerOf(context).read(downloadManagerProvider);
    int queued = 0;
    for (final EpisodeInfo episode in episodes) {
      if (!episode.playable) {
        continue;
      }
      manager.enqueue(widget.drama, episode);
      queued++;
    }
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(
            queued > 0
                ? 'Semua $queued episode ditambahkan ke unduhan — satu kali unduh langsung kebawa semuanya'
                : 'Tidak ada episode yang bisa diunduh',
          ),
        ),
      );
  }

  /// Unduh batch episode yang dicentang: Temukan EpisodeInfo berdasarkan nomor episode dan masukkan ke antrian satu per satu.
  void _downloadSelectedEpisodes(BuildContext context) {
    final List<EpisodeInfo>? episodes = widget.episodes;
    if (episodes == null) {
      return;
    }
    final DownloadManager manager =
        ProviderScope.containerOf(context).read(downloadManagerProvider);
    int queued = 0;
    for (final int number in _downloadSelected) {
      if (number - 1 >= episodes.length) {
        continue;
      }
      final EpisodeInfo episode = episodes[number - 1];
      if (!episode.playable) {
        continue;
      }
      manager.enqueue(widget.drama, episode);
      queued++;
    }
    setState(() {
      _downloadSelectMode = false;
      _downloadSelected.clear();
    });
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text('$queued episode ditambahkan ke unduhan')));
  }

  @override
  Widget build(BuildContext context) {
    final DetailPalette palette = DetailPalette.of(context);
    final int total = widget.episodes?.length ?? widget.fallbackEpisodes;
    final int visible =
        _expanded || total <= _initialLimit ? total : _initialLimit;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        if (widget.seasons.length > 1) ...<Widget>[
          // Pengguna drama multi-musim sering tidak tahu musim bisa diubah, beri petunjuk baris kecil.
          Text(
            'Drama ini punya beberapa musim, ketuk nama musim di bawah untuk berganti',
            style: TextStyle(
              fontSize: 11.5,
              height: 1.2,
              color: palette.textTertiary,
            ),
          ),
          const SizedBox(height: 8),
          _SeasonRow(
            seasons: widget.seasons,
            selectedIndex: widget.selectedSeasonIndex,
            onSelect: (int index) => widget.onSelectSeason?.call(index),
          ),
          const SizedBox(height: 12),
        ],
        if (total <= 0)
          Text(
            'Musim ini belum tayang',
            style: TextStyle(
              fontSize: 12.5,
              color: palette.textSecondary,
            ),
          )
        else ...<Widget>[
          Row(
            children: <Widget>[
              const Spacer(),
              TextButton.icon(
                onPressed: () => _downloadAllEpisodes(context),
                icon: const Icon(Icons.download_for_offline_rounded, size: 16),
                label: const Text(
                  'Unduh Semua',
                  style: TextStyle(fontSize: 12),
                ),
              ),
              const SizedBox(width: 4),
              TextButton.icon(
                onPressed: () => setState(() {
                  _downloadSelectMode = !_downloadSelectMode;
                  _downloadSelected.clear();
                }),
                icon: Icon(
                  _downloadSelectMode
                      ? Icons.close_rounded
                      : Icons.download_rounded,
                  size: 16,
                ),
                label: Text(
                  _downloadSelectMode ? 'Batal' : 'Unduh Massal',
                  style: const TextStyle(fontSize: 12),
                ),
              ),
            ],
          ),
          if (_downloadSelectMode)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(
                'Pilih episode yang mau diunduh(tekan lama satu episode untuk langsung mengunduh)',
                style: TextStyle(
                  fontSize: 11.5,
                  color: palette.textTertiary,
                ),
              ),
            ),
          // Jumlah kolom menyesuaikan dengan lebar yang tersedia, sel meringankan sisa, hindari saat lebar tetap 44
          // Hanya beberapa dp kurang satu kolom penuh, sisi kanan menumpuk ruang besar (issue #95).
          LayoutBuilder(
            builder: (BuildContext context, BoxConstraints constraints) {
              const double gap = 8;
              const double minChipWidth = 44;
              final double maxW = constraints.maxWidth;
              final int columns =
                  ((maxW + gap) / (minChipWidth + gap)).floor().clamp(4, 12);
              final double chipWidth =
                  (maxW - (columns - 1) * gap) / columns;
              return Wrap(
                spacing: gap,
                runSpacing: 8,
                children: <Widget>[
                  for (int index = 0; index < visible; index++)
                    _EpisodeChip(
                      width: chipWidth,
                      number: index + 1,
                  selected: _downloadSelectMode
                      ? _downloadSelected.contains(index + 1)
                      : index + 1 == widget.selectedEpisode,
                  enabled: _playableAt(index),
                  focusNode: index == 0 ? _firstEpisodeFocus : null,
                  onLongPress: () => _downloadAt(context, index),
                  onTap: () {
                    if (_downloadSelectMode) {
                      setState(() {
                        if (!_downloadSelected.add(index + 1)) {
                          _downloadSelected.remove(index + 1);
                        }
                      });
                      return;
                    }
                    if (!_playableAt(index)) {
                      ScaffoldMessenger.of(context)
                        ..hideCurrentSnackBar()
                        ..showSnackBar(
                          const SnackBar(content: Text('Episode ini belum bisa diputar')),
                        );
                      return;
                    }
                    widget.onSelect(index + 1);
                  },
                    ),
                ],
              );
            },
          ),
          if (_downloadSelectMode && _downloadSelected.isNotEmpty) ...<Widget>[
            const SizedBox(height: 12),
            AppPillButton(
              label: 'Unduh ${_downloadSelected.length} episode terpilih',
              icon: Icons.download_rounded,
              onPressed: () => _downloadSelectedEpisodes(context),
              expand: true,
              height: 46,
              radius: 12,
              fontSize: 14,
              fontWeight: FontWeight.w600,
              horizontalPadding: 20,
            ),
          ],
        ],
        if (total > visible) ...<Widget>[
          const SizedBox(height: 10),
          Center(
            child: TextButton(
              onPressed: () => setState(() => _expanded = true),
              child: Text('Buka semua $total episode', style: const TextStyle(fontSize: 12.5)),
            ),
          ),
        ],
        const SizedBox(height: 16),
        AppPillButton(
          label: widget.isPreparingPlayback ? 'Menyiapkan pemutaran…' : 'Putar Sekarang',
          icon: widget.isPreparingPlayback ? null : Icons.play_arrow_rounded,
          onPressed: widget.isPreparingPlayback ? null : widget.onPlay,
          expand: true,
          height: 52,
          radius: 14,
          fontSize: 15.5,
          fontWeight: FontWeight.w700,
          horizontalPadding: 20,
        ),
      ],
    );
  }
}

/// Tombol nomor episode tunggal: keadaan terpilih dasar terang teks gelap, satu set visual dengan chip musim.
class _EpisodeChip extends StatelessWidget {
  const _EpisodeChip({
    required this.number,
    required this.selected,
    required this.onTap,
    this.width = 44,
    this.enabled = true,
    this.focusNode,
    this.onLongPress,
  });

  /// Hanya dikirim untuk episode pertama: dipakai untuk menyambungkan fokus remote TV ke daftar baru setelah ganti musim.
  final FocusNode? focusNode;

  /// Lebar kotak: didapatkan dari pembagian lebar tersedia oleh LayoutBuilder luar.
  final double width;

  final int number;
  final bool selected;
  final VoidCallback onTap;

  /// Tekan lama untuk mengunduh episode; tidak merespon jika kosong.
  final VoidCallback? onLongPress;

  /// false berarti server melarang memutar episode ini, diabuhi tapi masih bisa diklik (klik akan menampilkan pesan).
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final DetailPalette palette = DetailPalette.of(context);
    final Color background = !enabled
        ? palette.surfaceMuted.withValues(alpha: 0.5)
        : selected
        ? palette.chipSelectedBg
        : palette.surfaceMuted;
    return Material(
      color: background,
      borderRadius: BorderRadius.circular(10),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        focusNode: focusNode,
        onLongPress: onLongPress,
        child: SizedBox(
          width: width,
          height: 44,
          child: Center(
            child: Text(
              '$number',
              style: TextStyle(
                fontSize: 14,
                height: 1.1,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                color: !enabled
                    ? palette.textDisabled
                    : selected
                    ? palette.chipSelectedFg
                    : palette.textPrimary,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SynopsisSection extends StatelessWidget {
  const _SynopsisSection({required this.drama, this.payType = 0});

  final Drama drama;

  /// Tipe paywall (0 gratis / 1 membership / 2 beli per episode), hanya sebagai info tanpa memblokir.
  final int payType;

  @override
  Widget build(BuildContext context) {
    final DetailPalette palette = DetailPalette.of(context);
    final List<(String, String)> rows = <(String, String)>[
      ('Kategori', zhUi(drama.category)),
      ('Tipe', zhUi(drama.kind)),
      ('Jumlah Episode', 'Total ${drama.episodes} episode'),
      ('Skor', drama.ratingLabel),
      ('Status', 'Semua episode sudah rilis'),
      if (payType == 1) ('Tonton', 'Khusus Anggota'),
      if (payType == 2) ('Tonton', 'Beli per Episode'),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        for (final (String label, String value) in rows)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Row(
              children: <Widget>[
                SizedBox(
                  width: 62,
                  child: Text(
                    label,
                    style: TextStyle(
                      fontSize: 11.5,
                      height: 1.2,
                      color: palette.textTertiary,
                    ),
                  ),
                ),
                Expanded(
                  child: Text(
                    value,
                    style: TextStyle(
                      fontSize: 12.5,
                      height: 1.2,
                      color: palette.textPrimary,
                    ),
                  ),
                ),
              ],
            ),
          ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: <Widget>[
            for (final String tag in <String>[
              zhUi(drama.category),
              ...drama.tags.map(zhUi),
              zhUi(drama.kind),
            ])
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                decoration: BoxDecoration(
                  color: palette.surfaceMuted,
                  borderRadius: BorderRadius.circular(7),
                  border: Border.all(
                    color: palette.hairline,
                    width: 0.8,
                  ),
                ),
                child: Text(
                  tag,
                  style: TextStyle(
                    fontSize: 10.5,
                    height: 1.2,
                    color: palette.textSecondary,
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 14),
        Row(
          children: <Widget>[
            Icon(
              Icons.update_rounded,
              size: 14,
              color: palette.textTertiary,
            ),
            const SizedBox(width: 5),
            Text(
              'Semua episode sudah rilis · dukung 1080P & kecepatan',
              style: TextStyle(
                fontSize: 11,
                height: 1.2,
                color: palette.textTertiary,
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _RelatedCard extends StatelessWidget {
  const _RelatedCard({required this.drama, required this.onTap});

  final Drama drama;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final DetailPalette palette = DetailPalette.of(context);
    return SizedBox(
      width: 108,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(11),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            SizedBox(
              height: 142,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(11),
                child: PosterArtwork(drama: drama),
              ),
            ),
            const SizedBox(height: 7),
            AutoTranslateText(
              drama.title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11.5,
                height: 1.35,
                color: palette.textPrimary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
