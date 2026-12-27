import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app_state/category_prefs.dart';
import '../data/remote/openhongguo_service.dart';
import '../models/catalog.dart';
import '../models/drama.dart';
import '../providers/data_providers.dart';
import '../services/translate/translate_service.dart';
import '../theme/app_colors.dart';
import '../utils/zh_ui.dart';
import '../widgets/ambient_glow.dart';
import '../widgets/app_icon_button.dart';
import '../widgets/app_pill_button.dart';
import '../widgets/drama_card.dart';
import '../widgets/empty_state.dart';
import '../widgets/page_layout.dart';
import '../widgets/soft_chip.dart';
import 'drama_detail_screen.dart';
import 'search_screen.dart';

class CategoryScreen extends ConsumerStatefulWidget {
  const CategoryScreen({super.key});

  @override
  ConsumerState<CategoryScreen> createState() => _CategoryScreenState();
}

class _CategoryScreenState extends ConsumerState<CategoryScreen> {
  /// Penyusunan baris filter: secara default hanya menampilkan kelompok pertama (genre), yang lainnya disusun dan dapat diperluas dengan satu klik.
  bool _filtersExpanded = false;
  /// Nilai yang dipilih oleh setiap filter kelompok: setiap kelompok adalah pilihan tunggal, maksimal satu; hilang atau kosong berarti tetap di
  /// "Semua" (item pertama). Union dari multi-pilihan tidak sesuai dengan interaksi klien Hongguo.
  final Map<String, Set<String>> _selected = <String, Set<String>>{};
  /// halaman berikutnya yang ditambahkan oleh "Load More" (firstPage di-cache oleh filterResultProvider).
  List<Drama> _more = const <Drama>[];
  String _moreCursor = '';
  bool _moreHasMore = false;
  /// selectionsKey dari halaman tambahan: Diperlukan tidak konsisten dengan key saat ini, artinya sudah kedaluwarsa, tidak ikut ditampilkan.
  String? _moreFor;
  bool _loadingMore = false;
  /// Inkrementasi generasi: setelah mengubah filter, hasil semua permintaan 'muat lebih lanjut' lama dibatalkan.
  int _pagingGeneration = 0;
  /// Panel yang berhasil dimuat terakhir: saat berpindah scene, panel baru masih dalam perjalanan, jadi gunakan ini untuk merender judul,
  /// Hindari judul area hasil kembali ke 'Semua' secara tiba-tiba.
  List<FilterGroupData>? _lastGroups;

  /// Nilai genre yang dipilih saat ini: `short_play` / `comic_series` / `ai_series`, kosong berarti 'Semua'.
  String _genreValue() {
    final Set<String>? genres = _selected['genre'];
    if (genres == null || genres.length != 1) {
      return '';
    }
    return genres.first;
  }

  /// Nilai genre yang valid; preferensi pemulihan dan perpindahan scene menggunakan ini sebagai acuan.
  static const Set<String> _kGenreValues = <String>{
    'short_play',
    'comic_series',
    'ai_series',
  };

  /// scene yang sesuai dengan genre: drama dan 'Semua' menggunakan scene default yang sama.
  String _scene() {
    final String genre = _genreValue();
    if (genre == 'comic_series' || genre == 'ai_series') {
      return genre;
    }
    return '';
  }

  @override
  void initState() {
    super.initState();
    // Pulihkan genre terpilih sebelumnya: drama animasi / AI drama adalah scene terpisah, panel dan nilai filter harus diikutkan.
    final String genre = categoryGenreNotifier.value;
    if (_kGenreValues.contains(genre)) {
      _selected['genre'] = <String>{genre};
    }
  }

  /// Daftar yang digabungkan dari halaman tambahan + halaman pertama (hanya menampilkan halaman pertama jika halaman tambahan kedaluwarsa).
  List<Drama> _mergedDramas(DramaPage? firstPage, String selectionsKey) {
    final bool chained = _moreFor == selectionsKey;
    return <Drama>[
      ...?firstPage?.items,
      if (chained) ..._more,
    ];
  }

  void _resetPaging() {
    _pagingGeneration++;
    _more = const <Drama>[];
    _moreCursor = '';
    _moreHasMore = false;
    _moreFor = null;
    _loadingMore = false;
  }

  /// Mengambil cursor halaman utama untuk mengambil halaman berikutnya; hasil ditambahkan dengan deduplikasi berdasar id.
  Future<void> _loadMore(String selectionsKey, DramaPage firstPage) async {
    if (_loadingMore) {
      return;
    }
    final bool chained = _moreFor == selectionsKey;
    final String cursor = chained ? _moreCursor : firstPage.cursor;
    if (cursor.isEmpty) {
      return;
    }
    final int generation = _pagingGeneration;
    setState(() => _loadingMore = true);
    try {
      final DramaPage next = await ref
          .read(catalogRepositoryProvider)
          .filter(
            selections: filterSelectionsFromKey(selectionsKey),
            cursor: cursor,
          );
      if (!mounted || generation != _pagingGeneration) {
        return;
      }
      setState(() {
        final Set<String> seen = <String>{
          for (final Drama drama in firstPage.items) drama.id,
          for (final Drama drama in _more) drama.id,
        };
        _more = <Drama>[
          ..._more,
          for (final Drama drama in next.items)
            if (seen.add(drama.id)) drama,
        ];
        _moreFor = selectionsKey;
        _moreCursor = next.cursor;
        // cursor tidak maju menunjukkan error pemutaran halaman di sisi server, berhenti di sini untuk mencegah loop tak berujung.
        _moreHasMore =
            next.hasMore && next.cursor.isNotEmpty && next.cursor != cursor;
      });
    } on ApiException catch (error) {
      if (mounted && generation == _pagingGeneration) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(SnackBar(content: Text(error.userMessage)));
      }
    } finally {
      if (mounted && generation == _pagingGeneration) {
        setState(() => _loadingMore = false);
      }
    }
  }

  void _onSearch() {
    openSearch(context);
  }

  /// Apakah grup ini berada dalam status filter selain 'Semua' (menampilkan paksa grup ini saat disimpan).
  bool _hasSelection(FilterGroupData group) {
    return _selected[group.key]?.isNotEmpty ?? false;
  }

  /// Daftar opsi setiap grup: panel sudah menyediakan tempat 'Semua' (item pertama value kosong atau label 'Semua'),
  /// digunakan langsung; jika tidak, tambahkan chip 'Semua' dengan value='' di bagian atas (yaitu item pertama yang dipilih secara default).
  List<(String, String)> _optionsFor(FilterGroupData group) {
    if (group.options.isEmpty) {
      return const <(String, String)>[];
    }
    final (String firstLabel, String firstValue) = group.options.first;
    final bool hasAll = firstValue.isEmpty || firstLabel == '全部';
    if (hasAll) {
      return group.options;
    }
    return <(String, String)>[
      ('Semua', ''),
      ...group.options,
    ];
  }

  bool _isSelected(FilterGroupData group, List<(String, String)> options, int index) {
    final Set<String>? values = _selected[group.key];
    if (values == null || values.isEmpty) {
      return index == 0;
    }
    return values.contains(options[index].$2);
  }

  /// Nilai yang dipilih saat ini dalam grup ini (pilihan tunggal); kosong jika tidak dipilih, yaitu 'Semua'.
  String _selectedValue(FilterGroupData group) {
    for (final String value in _selected[group.key] ?? const <String>{}) {
      if (value.isNotEmpty) {
        return value;
      }
    }
    return '';
  }

  void _toggle(FilterGroupData group, List<(String, String)> options, int index) {
    final String value = options[index].$2;
    setState(() {
      _resetPaging();
      final String sceneBefore = _scene();
      // Item pertama di setiap grup adalah 'Semua' (value kosong): klik untuk kembali ke status tanpa filter.
      if (index == 0 || value.isEmpty) {
        _selected.remove(group.key);
      } else {
        // Pilihan tunggal dalam grup: klik item lain langsung mengganti, klik item yang sudah dipilih tetap terpilih (untuk batal pilih gunakan 'Semua').
        _selected[group.key] = <String>{value};
      }
      // scene berubah: nilai grup lain adalah id scene lama, simpan hanya akan menghasilkan hasil kosong.
      if (_scene() != sceneBefore) {
        _selected.removeWhere((String key, Set<String> _) => key != 'genre');
      }
      // Genre adalah preferensi antar sesi: buka kategori lagi masih berhenti di scene yang sama.
      if (group.key == 'genre') {
        unawaited(saveCategoryGenre(_genreValue()));
      }
    });
  }

  /// Format kunci cache `key=v1,v2;key2=v3`: nilai dalam grup dan kunci antar grup diurutkan secara alfabetis,
  /// pilihan yang sama tidak peduli urutan kliknya akan mengenai cache yang sama; saat tidak ada filter, string kosong.
  ///
  /// langsung dihasilkan dari pilihan saat ini, tidak bergantung pada grup panel: panel tidak akan berubah secara asinkron saat scene berubah,
  /// Buang genre yang dipilih.
  String _selectionsKey() {
    final List<String> pairs = <String>[];
    for (final MapEntry<String, Set<String>> entry in _selected.entries) {
      final List<String> values = entry.value
          .where((String value) => value.isNotEmpty)
          .toList()
        ..sort();
      if (values.isEmpty) {
        continue;
      }
      pairs.add('${entry.key}=${values.join(',')}');
    }
    pairs.sort();
    return pairs.join(';');
  }

  /// Label opsi yang sedang dipilih per kelompok (urut sesuai panel).
  /// Label China sudah dipetakan zhUi; sisanya diterjemahkan di widget judul.
  List<String> _selectedLabels(List<FilterGroupData> groups) {
    final List<String> labels = <String>[];
    for (final FilterGroupData group in groups) {
      final Set<String> values = _selected[group.key] ?? const <String>{};
      for (final (String label, String value) in group.options) {
        if (value.isNotEmpty && values.contains(value)) {
          labels.add(zhUi(label));
        }
      }
    }
    return labels;
  }

  @override
  Widget build(BuildContext context) {
    final bool isWide = MediaQuery.sizeOf(context).width >= 840;
    final AppColors colors = context.colors;
    final double horizontal = horizontalPagePadding(context);
    final double contentWidth = pageContentWidth(context);
    final double gridAreaWidth = isWide
        ? (contentWidth - 240).clamp(320, contentWidth)
        : contentWidth;
    final int dramaColumns = dramaGridColumns(gridAreaWidth);
    final double dramaWidth =
        (gridAreaWidth - (dramaColumns - 1) * 11) / dramaColumns;
    final double dramaExtent = dramaWidth * 4 / 3 + 62;

    // Panel mengikuti jenis konten scene; ketika panel baru belum tampil, gunakan panel terakhir untuk merender judul.
    final AsyncValue<List<FilterGroupData>> panelAsync = ref.watch(
      filterPanelProvider(_scene()),
    );
    final List<FilterGroupData>? panelGroups = panelAsync.value;
    if (panelGroups != null) {
      _lastGroups = panelGroups;
    }
    final List<FilterGroupData>? groups = panelGroups ?? _lastGroups;
    final String selectionsKey = _selectionsKey();
    final bool showingAll = selectionsKey.isEmpty;

    // Semua/filter menggunakan filter API yang sama: selections kosong = daftar drama pendek lengkap.
    final AsyncValue<DramaPage> resultAsync = ref.watch(
      filterResultProvider(selectionsKey),
    );
    final DramaPage? firstPage = resultAsync.value;
    final List<Drama> dramas = _mergedDramas(firstPage, selectionsKey);
    final bool chained = _moreFor == selectionsKey;
    final bool hasMore =
        firstPage != null && (chained ? _moreHasMore : firstPage.hasMore);
    final bool resultLoading = resultAsync.isLoading && dramas.isEmpty;

    final List<Widget> resultSlivers = <Widget>[
      SliverToBoxAdapter(
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            isWide ? 0 : horizontal,
            isWide ? 4 : 22,
            isWide ? 0 : horizontal,
            12,
          ),
          child: Row(
            children: <Widget>[
              Expanded(
                child: showingAll
                    ? Text(
                        'Semua Drama',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 16,
                          height: 1.25,
                          fontWeight: FontWeight.w700,
                          color: colors.textPrimary,
                        ),
                      )
                    : _SelectionTitleText(
                        labels: _selectedLabels(
                          groups ?? const <FilterGroupData>[],
                        ),
                        style: TextStyle(
                          fontSize: 16,
                          height: 1.25,
                          fontWeight: FontWeight.w700,
                          color: colors.textPrimary,
                        ),
                      ),
              ),
              if (!resultLoading) ...<Widget>[
                const SizedBox(width: 12),
                Text(
                  hasMore ? 'Menampilkan ${dramas.length} judul' : 'Total ${dramas.length} judul',
                  style: TextStyle(
                    fontSize: 11,
                    height: 1.2,
                    color: colors.textTertiary,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      if (resultLoading)
        SliverPadding(
          padding: EdgeInsets.symmetric(horizontal: isWide ? 0 : horizontal),
          sliver: SliverGrid(
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: dramaColumns,
              mainAxisSpacing: 18,
              crossAxisSpacing: 11,
              mainAxisExtent: dramaExtent,
            ),
            delegate: SliverChildBuilderDelegate(
              (BuildContext context, int index) => const _SkeletonCard(),
              childCount: dramaColumns * 2,
            ),
          ),
        )
      else if (resultAsync.hasError && dramas.isEmpty)
        SliverToBoxAdapter(
          child: _LoadError(
            // Ambil teks berdasarkan kode error: hanya galat jaringan yang memandu untuk memeriksa jaringan, galat konten tidak menyesatkan pengguna.
            message: switch (resultAsync.error) {
              final ApiException error => error.userMessage,
              _ => 'Gagal memuat hasil filter, coba lagi nanti',
            },
            onRetry: () => ref.invalidate(filterResultProvider(selectionsKey)),
          ),
        )
      else if (dramas.isEmpty)
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.only(top: 36),
            child: EmptyState(
              icon: Icons.movie_filter_outlined,
              title: 'Genre ini sedang disiapkan',
              message: 'Coba genre lain, drama seru terus bertambah',
              actionLabel: 'Lihat Semua',
              onAction: () => setState(() {
                _resetPaging();
                _selected.clear();
                unawaited(saveCategoryGenre(''));
              }),
            ),
          ),
        )
      else
        SliverPadding(
          padding: EdgeInsets.symmetric(horizontal: isWide ? 0 : horizontal),
          sliver: SliverGrid(
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: dramaColumns,
              mainAxisSpacing: 18,
              crossAxisSpacing: 11,
              mainAxisExtent: dramaExtent,
            ),
            delegate: SliverChildBuilderDelegate((
              BuildContext context,
              int index,
            ) {
              final Drama drama = dramas[index];
              return DramaCard(
                drama: drama,
                onTap: () => openDramaDetail(context, drama),
              );
            }, childCount: dramas.length),
          ),
        ),
      if (hasMore && dramas.isNotEmpty)
        SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.fromLTRB(
              isWide ? 0 : horizontal,
              14,
              isWide ? 0 : horizontal,
              6,
            ),
            child: Center(
              child: AppPillButton(
                label: _loadingMore ? 'Memuat…' : 'Muat lagi',
                onPressed: _loadingMore
                    ? null
                    : () => _loadMore(selectionsKey, firstPage),
              ),
            ),
          ),
        ),
      const SliverToBoxAdapter(child: SizedBox(height: 26)),
    ];

    final Widget header = Padding(
      padding: EdgeInsets.fromLTRB(horizontal, 12, horizontal - 8, 0),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: <Widget>[
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  'Kategori',
                  style: TextStyle(
                    fontSize: 26,
                    height: 1.2,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.2,
                    color: colors.textPrimary,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  'Temukan drama berikutnya berdasarkan genre',
                  style: TextStyle(
                    fontSize: 12,
                    height: 1.3,
                    color: colors.textSecondary,
                  ),
                ),
              ],
            ),
          ),
          AppIconButton(
            icon: Icons.search_rounded,
            tooltip: 'Cari',
            onPressed: _onSearch,
            size: 38,
            iconSize: 22,
            plain: true,
          ),
        ],
      ),
    );

    if (isWide) {
      return AmbientGlow(
        child: SafeArea(
          bottom: false,
          child: Column(
            children: <Widget>[
              header,
              const SizedBox(height: 16),
              Expanded(
                child: Padding(
                  padding: EdgeInsets.symmetric(horizontal: horizontal),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      SizedBox(
                        width: 220,
                        child: SingleChildScrollView(
                          padding: const EdgeInsets.only(bottom: 24),
                          child: _buildDesktopSidebarPanel(context, panelAsync),
                        ),
                      ),
                      const SizedBox(width: 20),
                      Expanded(child: CustomScrollView(slivers: resultSlivers)),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }

    return AmbientGlow(
      child: SafeArea(
        bottom: false,
        child: CustomScrollView(
          slivers: <Widget>[
            SliverToBoxAdapter(child: header),
            SliverPadding(
              padding: EdgeInsets.fromLTRB(horizontal, 16, horizontal, 0),
              sliver: SliverToBoxAdapter(
                child: _buildPanel(context, panelAsync),
              ),
            ),
            ...resultSlivers,
          ],
        ),
      ),
    );
  }

  /// Panel filter kiri untuk desktop: setiap grup memiliki dropdown pilihan tunggal, semua grup muat dalam satu layar tanpa scroll.
  Widget _buildDesktopSidebarPanel(
    BuildContext context,
    AsyncValue<List<FilterGroupData>> panelAsync,
  ) {
    final AppColors colors = context.colors;
    return panelAsync.when(
      skipLoadingOnReload: true,
      data: (List<FilterGroupData> groups) {
        final List<FilterGroupData> rows = <FilterGroupData>[
          for (final FilterGroupData group in groups)
            if (group.options.isNotEmpty) group,
        ];
        return Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: colors.surface,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: colors.hairline, width: 0.8),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              for (int g = 0; g < rows.length; g++) ...<Widget>[
                if (g > 0) const SizedBox(height: 8),
                Builder(
                  builder: (BuildContext context) {
                    final List<(String, String)> options = _optionsFor(rows[g]);
                    return _FilterSelect(
                      group: rows[g],
                      options: options,
                      value: _selectedValue(rows[g]),
                      onSelected: (int index) =>
                          _toggle(rows[g], options, index),
                    );
                  },
                ),
              ],
            ],
          ),
        );
      },
      loading: () => const Padding(
        padding: EdgeInsets.all(16),
        child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
      ),
      error: (Object _, StackTrace _) => _LoadError(
        message: 'Gagal memuat pilihan filter',
        onRetry: () => ref.invalidate(filterPanelProvider(_scene())),
      ),
    );
  }

  /// Panel filter: setiap kelompok satu baris (nama kelompok + opsi kelompok digeser secara horizontal SoftChip), lengkap dengan tiga status.
  Widget _buildPanel(
    BuildContext context,
    AsyncValue<List<FilterGroupData>> panelAsync,
  ) {
    final AppColors colors = context.colors;
    return panelAsync.when(
      skipLoadingOnReload: true,
      data: (List<FilterGroupData> groups) {
        final List<FilterGroupData> rows = <FilterGroupData>[
          for (final FilterGroupData group in groups)
            if (group.options.isNotEmpty) group,
        ];
        // Mode penyimpanan hanya menampilkan grup pertama; grup yang sudah ada pilihan dipaksa tampil, hindari 'dipilih tapi tidak terlihat'.
        final List<FilterGroupData> visible =
            _filtersExpanded || rows.length <= 1
            ? rows
            : rows
                  .where(
                    (FilterGroupData group) =>
                        group == rows.first || _hasSelection(group),
                  )
                  .toList();
        return Column(
          children: <Widget>[
            for (final FilterGroupData group in visible)
              Builder(
                builder: (BuildContext context) {
                  final List<(String, String)> options = _optionsFor(group);
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 9),
                    child: Row(
                      children: <Widget>[
                        ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 44),
                          child: Text(
                            group.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11,
                              height: 1.2,
                              fontWeight: FontWeight.w600,
                              color: colors.textTertiary,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: SingleChildScrollView(
                            scrollDirection: Axis.horizontal,
                            child: Row(
                              children: <Widget>[
                                for (int i = 0; i < options.length; i++)
                                  Padding(
                                    padding: EdgeInsets.only(
                                      right: i == options.length - 1 ? 0 : 8,
                                    ),
                                    child: SoftChip(
                                      label: zhUi(options[i].$1),
                                      selected: _isSelected(group, options, i),
                                      onTap: () => _toggle(group, options, i),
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
            if (rows.length > 1)
              Align(
                alignment: Alignment.centerLeft,
                child: GestureDetector(
                  onTap: () =>
                      setState(() => _filtersExpanded = !_filtersExpanded),
                  behavior: HitTestBehavior.opaque,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      vertical: 6,
                      horizontal: 2,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Text(
                          _filtersExpanded ? 'Tutup filter' : 'Buka semua filter',
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                            color: colors.brand,
                          ),
                        ),
                        Icon(
                          _filtersExpanded
                              ? Icons.expand_less_rounded
                              : Icons.expand_more_rounded,
                          size: 16,
                          color: colors.brand,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        );
      },
      loading: () => const _PanelSkeleton(),
      error: (Object error, StackTrace stackTrace) => _LoadError(
        message: 'Panel filter gagal dimuat, periksa jaringan lalu coba lagi',
        onRetry: () => ref.invalidate(filterPanelProvider(_scene())),
      ),
    );
  }
}

/// Skeleton pemuatan panel filter: dua baris chips placeholder, sejajar tinggi satu baris panel nyata.
class _PanelSkeleton extends StatelessWidget {
  const _PanelSkeleton();

  @override
  Widget build(BuildContext context) {
    final AppColors colors = context.colors;

    Widget stub(double width) {
      return Container(
        height: 31,
        width: width,
        decoration: BoxDecoration(
          color: colors.surfaceMuted,
          borderRadius: BorderRadius.circular(10),
        ),
      );
    }

    return Column(
      children: <Widget>[
        Row(
          children: <Widget>[
            stub(30),
            const SizedBox(width: 8),
            stub(56),
            const SizedBox(width: 8),
            stub(48),
            const SizedBox(width: 8),
            stub(62),
          ],
        ),
        const SizedBox(height: 9),
        Row(
          children: <Widget>[
            stub(30),
            const SizedBox(width: 8),
            stub(52),
            const SizedBox(width: 8),
            stub(58),
          ],
        ),
      ],
    );
  }
}

/// Placeholder kartu drama, struktur konsisten dengan poster + dua baris teks DramaCard.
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

/// Grup filter desktop: satu baris dropdown pilihan tunggal (nama grup + nilai saat ini), dibuka menjadi menu opsi.
///
/// Memakai dropdown alih-alih chips horizontal agar 8 grup filter muat dalam satu layar, tak perlu scroll lagi.
class _FilterSelect extends StatelessWidget {
  const _FilterSelect({
    required this.group,
    required this.options,
    required this.value,
    required this.onSelected,
  });

  final FilterGroupData group;

  /// Daftar opsi yang sudah mengandung 'Semua' (item pertama value kosong) .
  final List<(String, String)> options;

  /// Nilai yang dipilih saat ini; string kosong berarti 'Semua'.
  final String value;

  /// Callback menerima indeks dari [options], sejalan dengan parameter `_toggle`.
  final ValueChanged<int> onSelected;

  @override
  Widget build(BuildContext context) {
    final AppColors colors = context.colors;
    final int selected = options.indexWhere(
      ((String, String) option) => option.$2 == value,
    );
    final int index = selected < 0 ? 0 : selected;
    return PopupMenuButton<int>(
      key: ValueKey<String>('filter-select-${group.key}'),
      tooltip: group.name,
      position: PopupMenuPosition.under,
      color: colors.surface,
      elevation: 8,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: colors.hairline, width: 0.8),
      ),
      onSelected: onSelected,
      itemBuilder: (BuildContext context) => <PopupMenuEntry<int>>[
        for (int i = 0; i < options.length; i++)
          PopupMenuItem<int>(
            key: ValueKey<String>('filter-option-${group.key}-${options[i].$2}'),
            value: i,
            height: 38,
            child: Row(
              children: <Widget>[
                Expanded(
                  child: Text(
                    options[i].$1,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12.5,
                      height: 1.2,
                      fontWeight: i == index ? FontWeight.w700 : FontWeight.w500,
                      color: i == index ? colors.brand : colors.textPrimary,
                    ),
                  ),
                ),
                if (i == index)
                  Icon(Icons.check_rounded, size: 15, color: colors.brand),
              ],
            ),
          ),
      ],
      child: Container(
        height: 36,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        decoration: BoxDecoration(
          color: colors.surfaceMuted,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: colors.hairline, width: 0.8),
        ),
        child: Row(
          children: <Widget>[
            Text(
              group.name,
              style: TextStyle(
                fontSize: 11,
                height: 1.2,
                fontWeight: FontWeight.w600,
                color: colors.textTertiary,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                options[index].$1,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.right,
                style: TextStyle(
                  fontSize: 12.5,
                  height: 1.2,
                  fontWeight: FontWeight.w600,
                  color: colors.textPrimary,
                ),
              ),
            ),
            const SizedBox(width: 4),
            Icon(
              Icons.keyboard_arrow_down_rounded,
              size: 18,
              color: colors.textTertiary,
            ),
          ],
        ),
      ),
    );
  }
}

/// Info gagal muat: ketuk seluruh kartu untuk retry (ref.inject oleh pemanggil).
class _LoadError extends StatelessWidget {
  const _LoadError({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 32),
      child: EmptyState(
        icon: Icons.cloud_off_rounded,
        title: 'Gagal memuat konten',
        message: message,
        actionLabel: 'Ketuk untuk coba lagi',
        onAction: onRetry,
      ),
    );
  }
}

/// Judul hasil filter: gabungan label terpilih tiap kelompok, semuanya
/// Bahasa Indonesia. Label server yang masih China diterjemahkan lewat
/// layanan terjemahan; yang belum siap dilewati sehingga tidak pernah
/// ada teks China di judul, lalu judul diperbarui begitu terjemahan tiba.
class _SelectionTitleText extends StatefulWidget {
  const _SelectionTitleText({required this.labels, required this.style});

  final List<String> labels;
  final TextStyle style;

  @override
  State<_SelectionTitleText> createState() => _SelectionTitleTextState();
}

class _SelectionTitleTextState extends State<_SelectionTitleText> {
  final Map<String, String> _map = <String, String>{};
  final Set<String> _inFlight = <String>{};

  @override
  void initState() {
    super.initState();
    _translatePending();
  }

  @override
  void didUpdateWidget(covariant _SelectionTitleText oldWidget) {
    super.didUpdateWidget(oldWidget);
    _translatePending();
  }

  Future<void> _translatePending() async {
    final List<String> pending = <String>[
      for (final String label in widget.labels)
        if (hasChinese(label) && !_map.containsKey(label) && !_inFlight.contains(label))
          label,
    ];
    if (pending.isEmpty) {
      return;
    }
    _inFlight.addAll(pending);
    try {
      final List<String> done = await TranslateService.instance.translateAll(
        pending,
        concurrency: 4,
        maxItems: 12,
      );
      if (!mounted) {
        return;
      }
      bool changed = false;
      for (int i = 0; i < pending.length; i++) {
        if (done[i] != pending[i]) {
          _map[pending[i]] = done[i];
          changed = true;
        }
      }
      if (changed) {
        setState(() {});
      }
    } catch (_) {
      // Gagal terjemahan: label dilewati, judul tetap Bahasa Indonesia.
    } finally {
      _inFlight.removeAll(pending);
    }
  }

  @override
  Widget build(BuildContext context) {
    final List<String> shown = <String>[
      for (final String label in widget.labels)
        _map[label] ?? (hasChinese(label) ? '' : label),
    ].where((String text) => text.isNotEmpty).toList();
    final String title = shown.isEmpty
        ? 'Drama Pilihan'
        : '${shown.join(' / ')} · Drama Pilihan';
    return Text(
      title,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: widget.style,
    );
  }
}
