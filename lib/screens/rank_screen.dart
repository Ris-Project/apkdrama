import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/catalog.dart';
import '../models/drama.dart';
import '../providers/data_providers.dart';
import '../theme/app_colors.dart';
import '../widgets/ambient_glow.dart';
import '../widgets/empty_state.dart';
import '../widgets/page_header.dart';
import '../widgets/page_layout.dart';
import '../widgets/rank_entries_sliver.dart';
import '../widgets/rank_menu.dart';
import '../widgets/rank_skeletons.dart';
import '../widgets/rank_tab_bar.dart';
import 'drama_detail_screen.dart';

class RankScreen extends ConsumerStatefulWidget {
  const RankScreen({super.key, this.showBack = true});

  /// Tampilkan tombol kembali saat masuk lewat push dari beranda; sebagai tab utama desktop, AppShell mengirim false.
  final bool showBack;

  @override
  ConsumerState<RankScreen> createState() => _RankScreenState();
}

class _RankScreenState extends ConsumerState<RankScreen> {
  /// Permintaan default: [contentId, boardId] dikirim sebagai string kosong, server memilih kategori dan papan peringkat default.
  static const List<String> _initialIds = <String>['', ''];

  List<String> _ids = _initialIds;

  /// Tab menu terakhir yang didapat: saat reload kategori, hindari Tab bar berkedip kosong.
  List<RankTab> _tabs = const <RankTab>[];

  /// contentId → boardId terakhir yang dikembalikan server, saat kembali ke kategori yang sudah dilihat, sorot terlebih dahulu berdasarkan ini.
  final Map<String, String> _knownBoards = <String, String>{};

  /// boardId → apakah peringkat ini adalah peringkat aktor, untuk mengubah bentuk kerangka saat memuat.
  final Map<String, bool> _actorBoards = <String, bool>{};

  AsyncValue<RankPage> get _pageAsync => ref.watch(rankPageProvider(_ids));

  void _onContentSelected(String contentId, String visibleContentId) {
    final bool sameDefaultRequest = _ids[0] == contentId && _ids[1].isEmpty;
    if (sameDefaultRequest &&
        (contentId == visibleContentId ||
            ref.read(rankPageProvider(_ids)).isLoading)) {
      return;
    }
    //boardId dibiarkan kosong: biarkan server mengembalikan peringkat default untuk kategori tersebut.
    setState(() => _ids = <String>[contentId, '']);
  }

  void _onBoardSelected(String contentId, String boardId) {
    if (_ids[0] == contentId && _ids[1] == boardId) {
      return;
    }
    setState(() => _ids = <String>[contentId, boardId]);
  }

  void _retry() {
    ref.invalidate(rankPageProvider(_ids));
  }

  void _openDrama(RankEntry entry) {
    final Drama? drama = entry.drama;
    if (drama != null) {
      openDramaDetail(context, drama);
    }
  }

  @override
  Widget build(BuildContext context) {
    final AppColors colors = context.colors;
    final double horizontal = horizontalPagePadding(context);
    final AsyncValue<RankPage> pageAsync = _pageAsync;
    final RankPage? page = pageAsync.value;
    if (page != null) {
      _remember(page);
    }

    final RankMenu menu = RankMenu.fromTabs(_tabs);
    final int contentIndex = menu.contentIndex(
      served: page?.contentId ?? '',
      requested: _ids[0],
    );
    final RankContentGroup? group = menu.groupAt(contentIndex);
    final List<RankTab> boards = group?.boards ?? const <RankTab>[];
    final String visibleContentId = group?.contentId ?? '';
    final int boardIndex = menu.boardIndex(
      contentIndex,
      served: page?.boardId ?? '',
      requested: _ids[1],
      known: _knownBoards,
    );
    final bool awaitingDefaultBoard =
        pageAsync.isLoading && page == null && _ids[1].isEmpty;
    final String pendingContent = visibleContentId;
    final String pendingBoard = _ids[1].isNotEmpty || boards.isEmpty
        ? _ids[1]
        : boards[boardIndex].boardId;
    // Selama muat terus pakai tipe leaderboard terakhir; saat server tidak kembalikan boardId, catat per kategori.
    final bool actorSkeleton =
        _actorBoards[pendingBoard.isNotEmpty ? pendingBoard : pendingContent] ??
        false;

    return Scaffold(
      backgroundColor: colors.page,
      body: AmbientGlow(
        child: Column(
          children: <Widget>[
            PageHeader(title: 'Peringkat', showBack: widget.showBack),
            Expanded(
              child: SafeArea(
                top: false,
                bottom: false,
                child: CustomScrollView(
                  slivers: <Widget>[
                    SliverToBoxAdapter(
                      child: _pad(
                        horizontal,
                        8,
                        Text(
                          'Peringkat Situs',
                          style: TextStyle(
                            fontSize: 12,
                            height: 1.3,
                            color: colors.textSecondary,
                          ),
                        ),
                      ),
                    ),
                    SliverToBoxAdapter(
                      child: _pad(
                        horizontal,
                        12,
                        menu.isEmpty
                            ? (pageAsync.isLoading
                                  ? const RankSkeletonTabs()
                                  : const SizedBox.shrink())
                            : RankTabBar(
                                contentLabels: menu.contentLabels,
                                contentIds: menu.contentIds,
                                selectedContentIndex: contentIndex,
                                onContentSelected: (String id) =>
                                    _onContentSelected(id, visibleContentId),
                                boardLabels: <String>[
                                  for (final RankTab board in boards)
                                    board.label,
                                ],
                                boardIds: <String>[
                                  for (final RankTab board in boards)
                                    board.boardId,
                                ],
                                selectedBoardIndex:
                                    awaitingDefaultBoard ? -1 : boardIndex,
                                onBoardSelected: _onBoardSelected,
                              ),
                      ),
                    ),
                    ..._bodySlivers(pageAsync, horizontal, actorSkeleton),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Simpan menu, ID yang benar-benar dipilih, dan jenis peringkat yang dikembalikan server, untuk digunakan sebagai placeholder saat beralih kategori.
  void _remember(RankPage page) {
    if (page.tabs.isNotEmpty) {
      _tabs = page.tabs;
    }
    final bool actor = page.entries.isNotEmpty &&
        page.entries.every((RankEntry e) => e.isActor);
    if (page.boardId.isNotEmpty) {
      _knownBoards[page.contentId] = page.boardId;
    }
    // Jika server tidak mengembalikan boardId (Mock, default leaderboard), kelompokkan per kategori agar skeleton bisa menggunakan bentuk sebelumnya.
    final String key = page.boardId.isNotEmpty ? page.boardId : page.contentId;
    if (key.isNotEmpty) {
      _actorBoards[key] = actor;
    }
    if (_ids[1].isNotEmpty) {
      _actorBoards[_ids[1]] = actor;
    }
  }

  Widget _pad(double horizontal, double top, Widget child) {
    return Padding(
      padding: EdgeInsets.fromLTRB(horizontal, top, horizontal, 0),
      child: child,
    );
  }

  /// Badan papan peringkat: ganti kategori/skeleton awal, error retry, data kosong, daftar normal.
  List<Widget> _bodySlivers(
    AsyncValue<RankPage> pageAsync,
    double horizontal,
    bool actorSkeleton,
  ) {
    // Saat mengubah kategori, provider mengganti key untuk memuat ulang: item lama tidak ditampilkan, hanya menyisakan Tab.
    if (pageAsync.isLoading && !pageAsync.hasValue) {
      return <Widget>[
        RankSkeletonSliver(
          horizontalPadding: horizontal,
          columns: rankColumns(MediaQuery.sizeOf(context).width),
          isActor: actorSkeleton,
        ),
        const SliverToBoxAdapter(child: SizedBox(height: 24)),
      ];
    }

    if (pageAsync.hasError && !pageAsync.isLoading) {
      return <Widget>[
        _messageSliver(
          EmptyState(
            icon: Icons.leaderboard_outlined,
            title: 'Gagal memuat peringkat',
            message: 'Sepertinya jaringan sedang rewel, coba lagi nanti',
            actionLabel: 'Muat Ulang',
            onAction: _retry,
          ),
        ),
      ];
    }

    // Baris drama pendek tanpa data episode tidak bisa membuka detail, disembunyikan langsung; baris aktor dirender berdasarkan tipe sendiri.
    final List<RankEntry> entries =
        pageAsync.value?.entries ?? const <RankEntry>[];
    final List<RankEntry> rows = entries
        .where((RankEntry e) => e.isActor || e.drama != null)
        .toList(growable: false);
    if (rows.isEmpty) {
      return <Widget>[
        _messageSliver(
          const EmptyState(
            icon: Icons.leaderboard_outlined,
            title: 'Peringkat sedang disiapkan',
            message: 'Drama seru sedang dikumpulkan, kembali lagi nanti',
          ),
        ),
      ];
    }

    return <Widget>[
      RankEntriesSliver(
        entries: rows,
        horizontalPadding: horizontal,
        onOpen: _openDrama,
      ),
      const SliverToBoxAdapter(child: SizedBox(height: 24)),
    ];
  }

  Widget _messageSliver(Widget child) {
    return SliverToBoxAdapter(
      child: Padding(
        padding: const EdgeInsets.only(top: 36),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[child, const SizedBox(height: 24)],
        ),
      ),
    );
  }
}
