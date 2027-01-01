import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app_state/search_history.dart';
import '../app_state/tv_prefs.dart';
import '../data/mappers.dart';
import '../data/remote/openhongguo_service.dart';
import '../data/repository/repositories.dart';
import '../models/catalog.dart';
import '../models/drama.dart';
import '../models/search_results.dart';
import '../providers/data_providers.dart';
import '../services/device_profile.dart';
import '../theme/app_colors.dart';
import '../widgets/ambient_glow.dart';
import '../widgets/app_icon_button.dart';
import '../widgets/app_pill_button.dart';
import '../widgets/auto_translate_text.dart';
import '../widgets/drama_card.dart';
import '../widgets/empty_state.dart';
import '../widgets/page_layout.dart';
import '../widgets/section_header.dart';
import '../widgets/soft_chip.dart';
import '../widgets/tv_search_keyboard.dart';
import 'drama_detail_screen.dart';

/// Pintu masuk halaman pencarian: push halaman pencarian layar penuh.
Future<void> openSearch(BuildContext context) {
  return Navigator.of(
    context,
  ).push(MaterialPageRoute<void>(builder: (BuildContext _) => const SearchScreen()));
}

/// Tiga keadaan halaman pencarian:
/// 1. Belum mengetik → [searchHomeProvider] (rekomendasi pencarian + daftar pencarian populer);
/// 2. Sedang mengetik (setelah 350ms debounce) → kata saran [suggestProvider];
/// 3. Sudah dikirim → grid hasil [searchResultProvider].
class SearchScreen extends ConsumerStatefulWidget {
  const SearchScreen({super.key});

  @override
  ConsumerState<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends ConsumerState<SearchScreen>
    with WidgetsBindingObserver {
  static const Duration _suggestDebounce = Duration(milliseconds: 350);

  final TextEditingController _controller = TextEditingController();
  final FocusNode _focusNode = FocusNode();

  /// Node fokus untuk item saran (cache berdasarkan nomor baris, baris pertama memiliki debugLabel untuk uji asersi):
  /// Tombol 'cari' di keyboard TV memindahkan fokus di sini, tidak langsung mengirimkan kandidat pertama.
  final Map<int, FocusNode> _suggestFocusNodes = <int, FocusNode>{};

  /// Apakah keyboard terakhir kali muncul.
  ///
  /// Dalam skenario remote/keyboard, setelah keyboard disembunyikan, input box masih memegang fokus, tombol arah akan diserapnya,
  /// menyebabkan daftar rekomendasi dan saran tidak bisa dipilih. Di sini dipantau insets jendela: keyboard dari "Terangkat"
  /// Saat kembali ke "Tutup", lakukan unfokus secara aktif untuk mengembalikan kontrol tombol arah ke halaman.
  bool _imeVisible = false;

  /// Draf kotak input (diperbarui setiap tekan tombol).
  String _draft = '';

  /// awalan saran setelah debounce; string kosong tidak pernah diminta.
  String _suggestQuery = '';

  /// Kata pencarian yang sudah dikirim; saat sama dengan draft, tampilkan keadaan hasil.
  String _committed = '';

  Timer? _debounce;

  /// Halaman tambahan yang ditambahkan (halaman pertama berasal dari [searchResultProvider]).
  List<Drama> _more = const <Drama>[];
  String _moreCursor = '';
  bool _moreHasMore = false;
  bool _loadingMore = false;

  /// [_more] termasuk kata kunci mana; setelah diganti, tidak diterapkan lagi untuk menghindari hasil yang tidak sesuai.
  String _moreFor = '';

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _focusNode.removeListener(_onSearchFocusChange);
    _debounce?.cancel();
    for (final FocusNode node in _suggestFocusNodes.values) {
      node.dispose();
    }
    _focusNode.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _focusNode.addListener(_onSearchFocusChange);
  }

  /// Dalam mode remote TV, saat kotak pencarian mendapatkan fokus, sistem input dipaksa muncul (issue #135):
  /// Saat fokus cahaya di TV tidak memunculkan keyboard, pemanggilan implisit Flutter juga sering tidak munculkan, harus melalui native
  /// SHOW_FORCED. Jika sudah tampil tidak dipanggil lagi; gagal dipanggil (insets selalu 0)
  /// Saat didChangeMetrics tidak akan salah dianggap 'telah disusun', dan fokus tidak akan hilang.
  void _onSearchFocusChange() {
    if (!tvControlModeNotifier.value || !_focusNode.hasFocus || _imeVisible) {
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _focusNode.hasFocus) {
        unawaited(showTvSystemKeyboard());
      }
    });
  }

  /// Kotak input sudah fokus (autofocus atau pindah dengan tombol arah) saat tekan tombol 'OK' remote lagi:
  /// Saat ini fokus tidak berubah, Tap tidak akan dikirim ulang, pastikan event tombol menyebar ke lapisan luar input box di sini untuk ditangkap.
  /// Izinkan jika keyboard sudah muncul, biarkan jendela keyboard sendiri menangani tombol.
  KeyEventResult _handleTvConfirmKey(FocusNode node, KeyEvent event) {
    if (!tvControlModeNotifier.value || _imeVisible) {
      return KeyEventResult.ignored;
    }
    if (event is! KeyDownEvent) {
      return KeyEventResult.ignored;
    }
    final LogicalKeyboardKey key = event.logicalKey;
    if (key != LogicalKeyboardKey.select &&
        key != LogicalKeyboardKey.enter &&
        key != LogicalKeyboardKey.numpadEnter) {
      return KeyEventResult.ignored;
    }
    unawaited(showTvSystemKeyboard());
    return KeyEventResult.handled;
  }

  /// Setelah keyboard ditutup, kembalikan fokus ke halaman: jika tidak, tombol arah akan tetap dipegang oleh kotak input,
  /// Tidak bisa memilih satu pun dari daftar saran/autocomplete.
  @override
  void didChangeMetrics() {
    super.didChangeMetrics();
    final double keyboard = MediaQueryData.fromView(
      WidgetsBinding.instance.platformDispatcher.views.first,
    ).viewInsets.bottom / MediaQuery.of(context).devicePixelRatio;
    final bool visible = keyboard > 0;
    if (_imeVisible && !visible && _focusNode.hasFocus) {
      _focusNode.unfocus();
    }
    _imeVisible = visible;
  }

  bool get _showResults =>
      _committed.isNotEmpty && _draft.trim() == _committed;

  bool get _showSuggestions => !_showResults && _draft.trim().isNotEmpty;

  void _onChanged(String value) {
    final String text = value.trim();
    _debounce?.cancel();
    if (text.isEmpty) {
      // String kosong tidak meminta saran kata, langsung kembali ke keadaan halaman utama.
      if (_draft.trim().isNotEmpty || _suggestQuery.isNotEmpty) {
        setState(() {
          _draft = '';
          _suggestQuery = '';
        });
      }
      return;
    }
    if (_draft != value) {
      setState(() => _draft = value);
    }
    _debounce = Timer(_suggestDebounce, () {
      if (!mounted || _suggestQuery == text) {
        return;
      }
      setState(() => _suggestQuery = text);
    });
  }

  void _resetPaging() {
    _more = const <Drama>[];
    _moreCursor = '';
    _moreHasMore = false;
    _moreFor = '';
  }

  /// Muat halaman berikutnya dan tambahkan. Kursor diambil dari respons terbaru berdasarkan kata kunci saat ini,
  /// Setelah mengganti kata, permintaan lama akan dibuang karena [_moreFor] / [_committed] tidak konsisten.
  Future<void> _loadMore(String query, SearchPage page) async {
    if (_loadingMore) {
      return;
    }
    final bool chained = _moreFor == query;
    final String cursor = chained ? _moreCursor : page.cursor;
    if (cursor.isEmpty) {
      return;
    }
    setState(() => _loadingMore = true);
    try {
      final SearchPage next = await ref
          .read(catalogRepositoryProvider)
          .searchPage(query, cursor: cursor);
      if (!mounted || query != _committed) {
        return;
      }
      setState(() {
        final Set<String> seen = <String>{
          for (final Drama drama in page.items) drama.id,
          for (final Drama drama in _more) drama.id,
        };
        _more = <Drama>[
          ..._more,
          for (final Drama drama in next.items)
            if (seen.add(drama.id)) drama,
        ];
        _moreFor = query;
        _moreCursor = next.cursor;
        _moreHasMore = next.hasMore;
      });
    } on ApiException catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(SnackBar(content: Text(error.userMessage)));
      }
    } finally {
      if (mounted) {
        setState(() => _loadingMore = false);
      }
    }
  }

  void _submit(String query) {
    final String text = query.trim();
    if (text.isEmpty) {
      _focusNode.requestFocus();
      return;
    }
    _debounce?.cancel();
    _focusNode.unfocus();
    // Masuk ke riwayat lokal: manual fallback, klik kata saran pencarian populer mengalir ke sini, klik tunggal bisa menimpa.
    unawaited(recordSearchKeyword(text));
    setState(() {
      _committed = text;
      _draft = text;
      _suggestQuery = '';
      _resetPaging();
      if (_controller.text != text) {
        _controller.text = text;
        _controller.selection = TextSelection.collapsed(offset: text.length);
      }
    });
  }

  /// Kosongkan input dan kembali ke keadaan beranda (juga sebagai fallback untuk hasil kosong).
  void _clear() {
    _debounce?.cancel();
    // Dalam tata letak keyboard TV, kotak teks tidak ada di pohon, cukup biarkan fokus di keyboard, jangan rebut kembali.
    if (!tvControlModeNotifier.value) {
      _focusNode.requestFocus();
    }
    setState(() {
      _controller.clear();
      _draft = '';
      _suggestQuery = '';
      _committed = '';
      _resetPaging();
    });
  }

  /// Entri pencarian populer langsung ke detail: membangun Drama minimal dari kata kandidat, field yang hilang disembunyikan oleh UI secara otomatis.
  void _openCandidate(SearchCandidate candidate) {
    final Drama drama = Drama(
      id: candidate.seriesId,
      title: candidate.text,
      kind: 'Drama',
      category: 'Drama',
      tags: const <String>['Drama'],
      episodes: candidate.episodeCount,
      rating: 0,
      viewers: '',
      description: '',
      coverColors: paletteFor(candidate.text),
      coverUrl: candidate.coverUrl,
      episodeTitles: const <String>[],
    );
    openDramaDetail(context, drama);
  }

  @override
  Widget build(BuildContext context) {
    final double horizontal = horizontalFormPadding(context, maxWidth: 920);
    // Kolom kanan tata letak keyboard TV hanya mengambil lebar di luar keyboard, padding dalam kolom kanan dan grid hasil dihitung berdasarkan kolom kanan.
    final bool tvMode = tvControlModeNotifier.value;
    final double sliverHorizontal = tvMode ? 0 : horizontal;
    final double contentWidth = tvMode
        ? MediaQuery.sizeOf(context).width - horizontal * 2 - 420 - 24
        : pageContentWidth(context);

    final List<Widget> bodySlivers = _showResults
        ? _resultSlivers(sliverHorizontal, contentWidth)
        : _showSuggestions
        ? _suggestSlivers(sliverHorizontal)
        : _homeSlivers(sliverHorizontal);

    // Tata letak remote TV: sisi kiri keyboard pinyin penuh, sisi kanan menggunakan kembali area hasil tiga status yang sama (issue #135
    // Lanjutan). String pinyin hanya bisa digunakan untuk mendapatkan kandidata kata Tiongkok dari antarmuka saran, tidak bisa langsung digunakan untuk antarmuka pencarian.
    if (tvMode) {
      return _buildTvLayout(context, horizontal, bodySlivers);
    }

    return Scaffold(
      body: AmbientGlow(
        child: SafeArea(
          bottom: false,
          child: CustomScrollView(
            slivers: <Widget>[
              SliverToBoxAdapter(child: _buildTopBar(context, horizontal)),
              ...bodySlivers,
              const SliverToBoxAdapter(child: SizedBox(height: 26)),
            ],
          ),
        ),
      ),
    );
  }

  // ---------------------------------------------------------- Tata letak remote TV.

  void _tvAppend(String ch) {
    final String text = _controller.text + ch;
    _controller.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
    _onChanged(text);
  }

  void _tvDelete() {
    final String text = _controller.text;
    if (text.isEmpty) {
      return;
    }
    final List<int> runes = text.runes.toList()..removeLast();
    final String next = String.fromCharCodes(runes);
    _controller.value = TextEditingValue(
      text: next,
      selection: TextSelection.collapsed(offset: next.length),
    );
    _onChanged(next);
  }

  /// Tombol 'cari' di keyboard: hanya pindahkan fokus ke kandidat pertama di sebelah kanan, tidak langsung mencari.
  ///
  /// String pinyin tidak bisa digunakan untuk pencarian, tetapi saran pertama sering judul drama spesifik (misal, mengetik zongcai
  /// jika posisi pertama adalah nama lengkap drama seorang CEO, pengiriman langsung akan menyebabkan pencarian yang tidak akurat; pengguna harus menentukan pilihannya
  /// Kata kandidat mana yang dicari lagi. Saug belum terimplementasi, tidak melakukan apa-apa, tunggu hasil debouncing.
  void _tvFocusFirstCandidate() {
    if (_showResults) {
      return;
    }
    final String query = _draft.trim();
    if (query.isEmpty || query != _suggestQuery) {
      return;
    }
    final List<String>? candidates =
        ref.read(suggestProvider(query)).asData?.value;
    if (candidates == null || candidates.isEmpty) {
      return;
    }
    _suggestFocusNodes[0]?.requestFocus();
  }

  Widget _buildTvLayout(
    BuildContext context,
    double horizontal,
    List<Widget> bodySlivers,
  ) {
    return Scaffold(
      body: AmbientGlow(
        child: SafeArea(
          bottom: false,
          child: Padding(
            padding: EdgeInsets.fromLTRB(horizontal, 10, horizontal, 0),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                SizedBox(
                  width: 420,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      Row(
                        children: <Widget>[
                          AppIconButton(
                            icon: Icons.arrow_back_ios_new_rounded,
                            tooltip: 'Kembali',
                            onPressed: () =>
                                Navigator.of(context).maybePop(),
                            size: 38,
                            iconSize: 20,
                            plain: true,
                          ),
                          const SizedBox(width: 8),
                          Text(
                            'Cari',
                            style: TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w700,
                              color: context.colors.textPrimary,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 16),
                      TvSearchKeyboard(
                        query: _draft,
                        onAppend: _tvAppend,
                        onDelete: _tvDelete,
                        onClear: _clear,
                        onSearch: _tvFocusFirstCandidate,
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 24),
                Expanded(
                  child: CustomScrollView(
                    slivers: <Widget>[
                      ...bodySlivers,
                      const SliverToBoxAdapter(child: SizedBox(height: 26)),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildTopBar(BuildContext context, double horizontal) {
    final AppColors colors = context.colors;
    return Padding(
      padding: EdgeInsets.fromLTRB(horizontal - 8, 6, horizontal, 4),
      child: Row(
        children: <Widget>[
          AppIconButton(
            icon: Icons.arrow_back_ios_new_rounded,
            tooltip: 'Kembali',
            onPressed: () => Navigator.of(context).maybePop(),
            size: 38,
            iconSize: 20,
            plain: true,
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 13),
              decoration: BoxDecoration(
                color: colors.surface,
                borderRadius: BorderRadius.circular(21),
                border: Border.all(color: colors.hairline, width: 0.8),
              ),
              // Focus luar hanya meneruskan tombol konfirmasi (memunculkan keyboard TV), tidak meminta fokus sendiri.
              child: Focus(
                canRequestFocus: false,
                onKeyEvent: _handleTvConfirmKey,
                child: TextField(
                controller: _controller,
                focusNode: _focusNode,
                autofocus: true,
                onTap: () {
                  if (tvControlModeNotifier.value) {
                    unawaited(showTvSystemKeyboard());
                  }
                },
                textInputAction: TextInputAction.search,
                cursorColor: colors.brand,
                style: TextStyle(
                  fontSize: 14,
                  height: 1.25,
                  color: colors.textPrimary,
                ),
                decoration: InputDecoration(
                  isDense: true,
                  border: InputBorder.none,
                  hintText: 'Cari drama / judul',
                  hintStyle: TextStyle(
                    fontSize: 13,
                    height: 1.25,
                    color: colors.textTertiary,
                  ),
                  contentPadding: const EdgeInsets.symmetric(vertical: 11),
                  suffixIcon: _draft.isEmpty
                      ? null
                      : IconButton(
                          tooltip: 'Kosongkan',
                          onPressed: _clear,
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints.tightFor(
                            width: 26,
                            height: 26,
                          ),
                          icon: Icon(
                            Icons.cancel_rounded,
                            size: 17,
                            color: colors.textTertiary,
                          ),
                        ),
                ),
                onSubmitted: _submit,
                onChanged: _onChanged,
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
          AppPillButton(
            label: 'Cari',
            onPressed: () => _submit(_controller.text),
            height: 38,
            horizontalPadding: 15,
            fontSize: 13.5,
          ),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------- Mode beranda.

  List<Widget> _homeSlivers(double horizontal) {
    final AsyncValue<SearchHome> async = ref.watch(searchHomeProvider);
    // Riwayat adalah data lokal, tidak terpengaruh oleh kegagalan API pencarian populer, jadi diletakkan di luar async.when.
    return <Widget>[..._historySlivers(horizontal), ...async.when(
      loading: () => <Widget>[
        SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.fromLTRB(horizontal, 14, horizontal, 0),
            child: const _HomeSkeleton(),
          ),
        ),
      ],
      error: (Object error, StackTrace stackTrace) => <Widget>[
        _errorSliver(
          icon: Icons.wifi_off_rounded,
          title: 'Gagal memuat tren',
          message: 'Sepertinya jaringan sedang rewel, coba lagi nanti',
          onRetry: () => ref.invalidate(searchHomeProvider),
        ),
      ],
      data: (SearchHome home) => <Widget>[
        if (home.guesses.isEmpty && home.hotBoard.isEmpty)
          _errorSliver(
            icon: Icons.local_fire_department_rounded,
            title: 'Belum ada data tren',
            message: 'Istirahat sebentar, kembali lagi nanti untuk lihat apa yang sedang ditonton',
            onRetry: () => ref.invalidate(searchHomeProvider),
            retryLabel: 'Segarkan',
          )
        else ...<Widget>[
          if (home.guesses.isNotEmpty) ...<Widget>[
            SliverToBoxAdapter(
              child: Padding(
                padding: EdgeInsets.fromLTRB(horizontal, 12, horizontal, 0),
                child: const SectionHeader(title: 'Tebakan pencarianmu'),
              ),
            ),
            SliverToBoxAdapter(
              child: SizedBox(
                height: 50,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  padding: EdgeInsets.symmetric(horizontal: horizontal),
                  itemCount: home.guesses.length,
                  separatorBuilder: (BuildContext _, int _) =>
                      const SizedBox(width: 8),
                  itemBuilder: (BuildContext context, int index) {
                    return Center(
                      child: SoftChip(
                        label: home.guesses[index].text,
                        selected: false,
                        onTap: () => _submit(home.guesses[index].text),
                      ),
                    );
                  },
                ),
              ),
            ),
          ],
          SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.fromLTRB(horizontal, 20, horizontal, 0),
              child: const SectionHeader(title: 'Sedang Tren'),
            ),
          ),
          if (home.hotBoard.isEmpty)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.only(top: 18),
                child: EmptyState(
                  icon: Icons.local_fire_department_rounded,
                  title: 'Sedang Tren masih kosong',
                  message: 'Kembali lagi nanti untuk lihat apa yang ramai',
                ),
              ),
            )
          else
            SliverPadding(
              padding: EdgeInsets.fromLTRB(horizontal + 6, 4, horizontal, 0),
              sliver: SliverList(
                delegate: SliverChildBuilderDelegate(
                  (BuildContext context, int index) {
                    final SearchCandidate candidate = home.hotBoard[index];
                    return _HotRow(
                      rank: index + 1,
                      candidate: candidate,
                      onTap: () => _openCandidate(candidate),
                    );
                  },
                  childCount: home.hotBoard.length,
                ),
              ),
            ),
        ],
      ],
    )];
  }

  /// Riwayat pencarian: data lokal, muncul sebelum "rekomendasi pencarian" (jejak pengguna diutamakan dari rekomendasi).
  ///
  /// Saat kosong, seluruh blok tidak dirender, tidak dibiarkan kosong.
  List<Widget> _historySlivers(double horizontal) {
    return <Widget>[
      SliverToBoxAdapter(
        child: ValueListenableBuilder<List<String>>(
          valueListenable: searchHistory,
          builder: (BuildContext context, List<String> keywords, Widget? _) {
            if (keywords.isEmpty) {
              return const SizedBox.shrink();
            }
            return Padding(
              padding: EdgeInsets.only(top: 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Padding(
                    padding: EdgeInsets.symmetric(horizontal: horizontal),
                    child: SectionHeader(
                      title: 'Riwayat Pencarian',
                      trailing: 'Kosongkan',
                      trailingIcon: Icons.delete_outline_rounded,
                      onTrailingTap: () => unawaited(clearSearchHistory()),
                      showChevron: false,
                    ),
                  ),
                  const SizedBox(height: 6),
                  SizedBox(
                    height: 50,
                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      padding: EdgeInsets.symmetric(horizontal: horizontal),
                      itemCount: keywords.length,
                      separatorBuilder: (BuildContext _, int _) =>
                          const SizedBox(width: 8),
                      itemBuilder: (BuildContext context, int index) {
                        final String keyword = keywords[index];
                        return Center(
                          child: SoftChip(
                            label: keyword,
                            selected: false,
                            onTap: () => _submit(keyword),
                            onLongPress: () =>
                                unawaited(removeSearchKeyword(keyword)),
                          ),
                        );
                      },
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    ];
  }

  // -------------------------------------------------------------- Mode saran kata.

  List<Widget> _suggestSlivers(double horizontal) {
    if (_suggestQuery.isEmpty) {
      // debounce wait for window: show skeleton first, no request.
      return <Widget>[
        SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.fromLTRB(horizontal + 6, 8, horizontal, 0),
            child: const _SuggestSkeleton(),
          ),
        ),
      ];
    }
    final AsyncValue<List<String>> async = ref.watch(
      suggestProvider(_suggestQuery),
    );
    return async.when(
      loading: () => <Widget>[
        SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.fromLTRB(horizontal + 6, 8, horizontal, 0),
            child: const _SuggestSkeleton(),
          ),
        ),
      ],
      error: (Object error, StackTrace stackTrace) => <Widget>[
        _errorSliver(
          icon: Icons.wifi_off_rounded,
          title: 'Gagal memuat saran kata',
          message: 'Sepertinya jaringan sedang rewel, coba lagi nanti',
          onRetry: () => ref.invalidate(suggestProvider(_suggestQuery)),
        ),
      ],
      data: (List<String> words) {
        if (words.isEmpty) {
          return <Widget>[
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.only(top: 18),
                child: EmptyState(
                  icon: Icons.search_off_rounded,
                  title: 'Belum ada saran kata',
                  message: 'Ketuk"Cari" langsung untuk mencari"$_suggestQuery", atau ganti kata',
                ),
              ),
            ),
          ];
        }
        return <Widget>[
          SliverPadding(
            padding: EdgeInsets.fromLTRB(horizontal + 6, 4, horizontal, 0),
            sliver: SliverList(
              delegate: SliverChildBuilderDelegate(
                (BuildContext context, int index) {
                  final String word = words[index];
                  return _SuggestRow(
                    word: word,
                    focusNode: _suggestFocusNodes.putIfAbsent(
                      index,
                      () => FocusNode(
                        debugLabel: index == 0
                            ? 'search.suggest.first'
                            : 'search.suggest.$index',
                      ),
                    ),
                    onTap: () => _submit(word),
                  );
                },
                childCount: words.length,
              ),
            ),
          ),
        ];
      },
    );
  }

  // ---------------------------------------------------------------- Mode hasil pencarian.

  List<Widget> _resultSlivers(double horizontal, double contentWidth) {
    final AsyncValue<SearchPage> async = ref.watch(
      searchResultProvider(_committed),
    );
    final int columns = dramaGridColumns(contentWidth);
    final double cardWidth = (contentWidth - (columns - 1) * 11) / columns;
    final double itemExtent = cardWidth * 4 / 3 + 62;
    return async.when(
      loading: () => <Widget>[
        SliverPadding(
          padding: EdgeInsets.fromLTRB(horizontal, 12, horizontal, 0),
          sliver: SliverGrid(
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: columns,
              mainAxisSpacing: 18,
              crossAxisSpacing: 11,
              mainAxisExtent: itemExtent,
            ),
            delegate: SliverChildBuilderDelegate(
              (BuildContext context, int index) => const _ResultSkeleton(),
              childCount: columns * 2,
            ),
          ),
        ),
      ],
      error: (Object error, StackTrace stackTrace) => <Widget>[
        _errorSliver(
          icon: Icons.wifi_off_rounded,
          title: 'Pencarian gagal',
          message: 'Sepertinya jaringan sedang rewel, coba lagi nanti',
          onRetry: () => ref.invalidate(searchResultProvider(_committed)),
        ),
      ],
      data: (SearchPage page) {
        final bool chained = _moreFor == _committed;
        final List<Drama> results = <Drama>[
          ...page.items,
          if (chained) ..._more,
        ];
        final bool hasMore = chained ? _moreHasMore : page.hasMore;
        // Dalam satu halaman resmi, ada 'judul cocok' dan 'rekomendasi untukmu', dipisah untuk dirender,
        // Hindari rekomendasi sejenis mendorong drama yang benar-benar dicari turun.
        final SearchResultGroups groups = groupSearchResults(
          results,
          _committed,
        );
        final String summary = groups.hasSuggested
            ? '"$_committed" · cocok ${groups.matched.length} judul · '
                  'Rekomendasi untukmu ${groups.suggested.length} judul'
            : '"$_committed" · menemukan ${results.length} karya';
        return <Widget>[
        SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.fromLTRB(horizontal, 8, horizontal, 0),
            child: Text(
              summary,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12,
                height: 1.3,
                color: context.colors.textSecondary,
              ),
            ),
          ),
        ),
        if (groups.isEmpty)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.only(top: 14),
              child: EmptyState(
                icon: Icons.search_off_rounded,
                title: 'Tidak menemukan drama terkait',
                message: 'Coba kata kunci lain, atau kembali ke Sedang Tren untuk melihat yang ramai',
                actionLabel: 'Kembali ke Sedang Tren',
                onAction: _clear,
              ),
            ),
          )
        else ...<Widget>[
          if (groups.matched.isNotEmpty)
            _resultGrid(
              horizontal: horizontal,
              items: groups.matched,
              columns: columns,
              itemExtent: itemExtent,
            ),
          if (groups.suggested.isNotEmpty) ...<Widget>[
            SliverToBoxAdapter(
              child: Padding(
                padding: EdgeInsets.fromLTRB(
                  horizontal,
                  groups.matched.isEmpty ? 12 : 24,
                  horizontal,
                  0,
                ),
                child: const SectionHeader(title: 'Rekomendasi untukmu'),
              ),
            ),
            _resultGrid(
              horizontal: horizontal,
              items: groups.suggested,
              columns: columns,
              itemExtent: itemExtent,
            ),
          ],
        ],
        if (hasMore)
          SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.fromLTRB(horizontal, 14, horizontal, 6),
              child: Center(
                child: AppPillButton(
                  label: _loadingMore ? 'Memuat…' : 'Muat lagi',
                  onPressed: _loadingMore
                      ? null
                      : () => _loadMore(_committed, page),
                ),
              ),
            ),
          ),
        ];
      },
    );
  }

  /// Grid hasil (hit / rekomendasi Anda) menggunakan format kartu yang sama.
  Widget _resultGrid({
    required double horizontal,
    required List<Drama> items,
    required int columns,
    required double itemExtent,
  }) {
    return SliverPadding(
      padding: EdgeInsets.fromLTRB(horizontal, 10, horizontal, 0),
      sliver: SliverGrid(
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: columns,
          mainAxisSpacing: 18,
          crossAxisSpacing: 11,
          mainAxisExtent: itemExtent,
        ),
        delegate: SliverChildBuilderDelegate(
          (BuildContext context, int index) {
            final Drama drama = items[index];
            return DramaCard(
              drama: drama,
              showSeasonBadge: true,
              onTap: () => openDramaDetail(context, drama),
            );
          },
          childCount: items.length,
        ),
      ),
    );
  }

  Widget _errorSliver({
    required IconData icon,
    required String title,
    required String message,
    required VoidCallback onRetry,
    String retryLabel = 'Ketuk untuk coba lagi',
  }) {
    return SliverToBoxAdapter(
      child: Padding(
        padding: const EdgeInsets.only(top: 18),
        child: EmptyState(
          icon: icon,
          title: title,
          message: message,
          actionLabel: retryLabel,
          onAction: onRetry,
        ),
      ),
    );
  }
}

/// Entri daftar pencarian populer: peringkat + judul + score di kanan; peringkat 1-3 di-highlight pakai rona warna brand.
class _HotRow extends StatelessWidget {
  const _HotRow({
    required this.rank,
    required this.candidate,
    required this.onTap,
  });

  final int rank;
  final SearchCandidate candidate;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final AppColors colors = context.colors;
    final bool top = rank <= 3;
    final Color rankColor = rank == 1
        ? colors.brand
        : top
        ? colors.rankGold
        : colors.textTertiary;
    return Semantics(
      button: true,
      label: 'Sedang Tren peringkat $rank, ${candidate.text}',
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 11),
          child: Row(
            children: <Widget>[
              SizedBox(
                width: 34,
                child: Text(
                  '$rank',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: top ? 22 : 17,
                    height: 1.1,
                    fontWeight: FontWeight.w800,
                    fontStyle: FontStyle.italic,
                    letterSpacing: -0.5,
                    color: rankColor,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: AutoTranslateText(
                  candidate.text,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 14.5,
                    height: 1.3,
                    fontWeight: top ? FontWeight.w600 : FontWeight.w500,
                    color: top ? colors.textPrimary : colors.textSecondary,
                  ),
                ),
              ),
              if (candidate.score.isNotEmpty) ...<Widget>[
                const SizedBox(width: 8),
                Icon(
                  Icons.local_fire_department_rounded,
                  size: 13,
                  color: colors.brand,
                ),
                const SizedBox(width: 3),
                Text(
                  candidate.score,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11.5,
                    height: 1.2,
                    fontWeight: FontWeight.w600,
                    color: colors.accentText,
                  ),
                ),
              ],
              const SizedBox(width: 6),
              Icon(
                Icons.chevron_right_rounded,
                size: 16,
                color: colors.textTertiary,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Entri kata saran: klik langsung mengirim pencarian.
class _SuggestRow extends StatelessWidget {
  const _SuggestRow({required this.word, required this.onTap, this.focusNode});

  final String word;
  final VoidCallback onTap;

  /// Node fokus remote: Tombol 'cari' keyboard TV digunakan untuk memindahkan fokus ke baris pertama.
  final FocusNode? focusNode;

  @override
  Widget build(BuildContext context) {
    final AppColors colors = context.colors;
    return Semantics(
      button: true,
      label: 'Cari $word',
      child: InkWell(
        onTap: onTap,
        focusNode: focusNode,
        borderRadius: BorderRadius.circular(10),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Row(
            children: <Widget>[
              Icon(Icons.search_rounded, size: 16, color: colors.textTertiary),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  word,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 14,
                    height: 1.35,
                    color: colors.textPrimary,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Icon(
                Icons.north_west_rounded,
                size: 15,
                color: colors.textTertiary,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Skeleton keadaan beranda: aliran chip + placeholder baris pencarian populer.
class _HomeSkeleton extends StatelessWidget {
  const _HomeSkeleton();

  @override
  Widget build(BuildContext context) {
    final Color base = context.colors.surfaceMuted;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        _bone(base, width: 88, height: 20),
        const SizedBox(height: 12),
        SizedBox(
          height: 36,
          // Konsisten dengan chip flow yang sebenarnya untuk horizontal scrollable, tidak overflow di layar sempit.
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: <Widget>[
                for (int i = 0; i < 5; i++) ...<Widget>[
                  if (i > 0) const SizedBox(width: 8),
                  _bone(base, width: 64 + (i % 3) * 12, height: 34, radius: 10),
                ],
              ],
            ),
          ),
        ),
        const SizedBox(height: 26),
        _bone(base, width: 72, height: 20),
        const SizedBox(height: 10),
        for (int i = 0; i < 5; i++) ...<Widget>[
          if (i > 0) const SizedBox(height: 10),
          _bone(base, width: double.infinity, height: 28, radius: 10),
        ],
      ],
    );
  }
}

/// Skeleton keadaan kata saran.
class _SuggestSkeleton extends StatelessWidget {
  const _SuggestSkeleton();

  @override
  Widget build(BuildContext context) {
    final Color base = context.colors.surfaceMuted;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        for (int i = 0; i < 4; i++) ...<Widget>[
          if (i > 0) const SizedBox(height: 18),
          Row(
            children: <Widget>[
              _bone(base, width: 16, height: 16, radius: 8),
              const SizedBox(width: 10),
              _bone(base, width: 120 + (i % 3) * 36, height: 16, radius: 8),
            ],
          ),
        ],
      ],
    );
  }
}

/// Skeleton grid hasil (placeholder poster isomorf dengan DramaCard).
class _ResultSkeleton extends StatelessWidget {
  const _ResultSkeleton();

  @override
  Widget build(BuildContext context) {
    final Color base = context.colors.surfaceMuted;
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
        _bone(base, width: 72, height: 12, radius: 4),
        const SizedBox(height: 5),
        _bone(base, width: 48, height: 9, radius: 4),
      ],
    );
  }
}

Widget _bone(Color color, {required double width, required double height, double radius = 6}) {
  return Container(
    width: width,
    height: height,
    decoration: BoxDecoration(
      color: color,
      borderRadius: BorderRadius.circular(radius),
    ),
  );
}
