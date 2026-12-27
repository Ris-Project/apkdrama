import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:apexduanju/data/repository/repositories.dart';
import 'package:apexduanju/models/catalog.dart';
import 'package:apexduanju/providers/data_providers.dart';
import 'package:apexduanju/screens/rank_screen.dart';
import 'package:apexduanju/theme/app_theme.dart';
import 'package:apexduanju/widgets/underline_tabs.dart';
import 'package:apexduanju/widgets/rank_entry_tile.dart';

const _tabs = <RankTab>[
  RankTab(
    label: 'Peringkat Rekomendasi',
    contentId: 'all',
    contentLabel: 'Semua',
    boardId: 'all_rec',
  ),
  RankTab(
    label: 'Peringkat Terpopuler',
    contentId: 'all',
    contentLabel: 'Semua',
    boardId: 'all_hot',
  ),
  RankTab(
    label: 'Peringkat Rekomendasi',
    contentId: 'human',
    contentLabel: 'Drama Nyata',
    boardId: 'human_rec',
  ),
  RankTab(
    label: 'Peringkat Terpopuler',
    contentId: 'human',
    contentLabel: 'Drama Nyata',
    boardId: 'human_hot',
  ),
  RankTab(
    label: '人气榜',
    contentId: 'actor',
    contentLabel: 'Aktor',
    boardId: 'actor_hot',
  ),
];

const _actorEntries = <RankEntry>[
  RankEntry(
    rank: 1,
    actorId: 'a',
    actor: 'Aktor A',
    score: '986.2万人气',
    intro: 'Karya: "Drama Contoh"',
    details: <String>['67 karya'],
  ),
  RankEntry(rank: 2, actorId: 'b', actor: 'Aktor B'),
  RankEntry(rank: 3, actorId: 'c', actor: 'Aktor C'),
];

class _RankRepository implements RankRepository {
  final calls = <(String, String)>[];
  Completer<RankPage>? pending;
  final pendingByContent = <String, Completer<RankPage>>{};
  bool fail = false;
  bool reverseTabs = false;

  @override
  Future<RankPage> rankPage({String? contentId, String? boardId}) async {
    calls.add((contentId ?? '', boardId ?? ''));
    if (fail) throw StateError('榜单暂不可用');
    if (pending != null) return pending!.future;
    if (pendingByContent[contentId] case final request?) return request.future;
    final content = contentId == null || contentId.isEmpty
        ? 'human'
        : contentId;
    final board = boardId == null || boardId.isEmpty
        ? (content == 'actor' ? 'actor_hot' : '${content}_hot')
        : boardId;
    return page(content, board);
  }

  RankPage page(String content, String board) => RankPage(
    tabs: reverseTabs ? _tabs.reversed.toList() : _tabs,
    contentId: content,
    boardId: board,
    entries: content == 'actor' ? _actorEntries : const <RankEntry>[],
  );
}

Future<void> _pump(
  WidgetTester tester,
  _RankRepository repository, {
  Size size = const Size(390, 844),
  double textScale = 1,
  bool dark = false,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [rankRepositoryProvider.overrideWithValue(repository)],
      child: MaterialApp(
        theme: dark ? AppTheme.dark : AppTheme.light,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
        home: const RankScreen(),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

UnderlineTabs _boardTabs(WidgetTester tester) => tester
    .widgetList<UnderlineTabs>(find.byType(UnderlineTabs))
    .firstWhere((tabs) => tabs.labels.contains('Peringkat Terpopuler'));

void main() {
  testWidgets('Kembali ke kategori menunggu papan default, tidak meng-highlight papan yang terakhir dilihat', (tester) async {
    final repository = _RankRepository();
    await _pump(tester, repository);
    await tester.tap(find.text('Peringkat Rekomendasi'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Semua'));
    await tester.pumpAndSettle();

    final request = Completer<RankPage>();
    repository.pendingByContent['human'] = request;
    await tester.tap(find.text('Drama Nyata'));
    await tester.pump();
    expect(repository.calls.last, ('human', ''));
    expect(_boardTabs(tester).selectedIndex, -1);
    request.complete(repository.page('human', 'human_hot'));
    await tester.pumpAndSettle();
    expect(_boardTabs(tester).selectedIndex, 1);
  });

  testWidgets('Setelah server fallback kategori, kategori asli bisa diminta lagi', (tester) async {
    final repository = _RankRepository();
    await _pump(tester, repository);
    final request = Completer<RankPage>();
    repository.pendingByContent['all'] = request;
    await tester.tap(find.text('Semua'));
    await tester.pump();
    await tester.tap(find.text('Semua'));
    await tester.pump();
    expect(repository.calls.where((call) => call == ('all', '')), hasLength(1));

    request.complete(repository.page('human', 'human_hot'));
    await tester.pumpAndSettle();
    repository.pendingByContent.remove('all');
    await tester.tap(find.text('Semua'));
    await tester.pumpAndSettle();
    expect(repository.calls.where((call) => call == ('all', '')), hasLength(2));
  });
  testWidgets('Papan bernama sama di kategori konten berbeda hanya menampilkan set kategori saat ini', (tester) async {
    await _pump(tester, _RankRepository());
    expect(find.text('Semua'), findsOneWidget);
    expect(find.text('Drama Nyata'), findsOneWidget);
    expect(find.text('Aktor'), findsOneWidget);
    expect(find.text('Peringkat Rekomendasi'), findsOneWidget);
    expect(find.text('Peringkat Terpopuler'), findsOneWidget);
    expect(_boardTabs(tester).selectedIndex, 1);
  });

  testWidgets('Pergantian dua tingkat meneruskan ID dengan benar dan nilai default kategori mengikuti respons', (tester) async {
    final repository = _RankRepository();
    await _pump(tester, repository);
    await tester.tap(find.text('Semua'));
    await tester.pumpAndSettle();
    expect(repository.calls.last, ('all', ''));
    expect(_boardTabs(tester).selectedIndex, 1);
    await tester.tap(find.text('Peringkat Rekomendasi'));
    await tester.pumpAndSettle();
    expect(repository.calls.last, ('all', 'all_rec'));
    expect(_boardTabs(tester).selectedIndex, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Setelah urutan Tab berubah, papan terpilih tetap dilokasi menurut ID', (tester) async {
    final repository = _RankRepository();
    await _pump(tester, repository);
    repository.reverseTabs = true;
    await tester.tap(find.text('Peringkat Rekomendasi'));
    await tester.pumpAndSettle();
    final tabs = _boardTabs(tester);
    expect(tabs.labels[tabs.selectedIndex], 'Peringkat Rekomendasi');
    expect(repository.calls.last, ('human', 'human_rec'));
  });

  testWidgets('Papan aktor menyembunyikan Tab level dua tunggal dan menampilkan field asli aktor', (tester) async {
    await _pump(tester, _RankRepository());
    await tester.tap(find.text('Aktor'));
    await tester.pumpAndSettle();
    expect(find.text('Aktor A'), findsOneWidget);
    expect(find.text('986.2万人气'), findsOneWidget);
    expect(find.textContaining('67 karya'), findsOneWidget);
    expect(find.textContaining('Drama Contoh'), findsOneWidget);
    expect(find.text('人气榜'), findsNothing);
    expect(find.text('Aktor B'), findsOneWidget);
    await tester.tap(find.text('Aktor A'));
    await tester.pumpAndSettle();
    expect(find.byType(RankScreen), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  for (final width in <double>[320, 800, 1280]) {
    testWidgets('Papan aktor pada lebar ${width.toInt()} tanpa overflow dan berkolom', (tester) async {
      await _pump(
        tester,
        _RankRepository(),
        size: Size(width, 900),
        textScale: 1.3,
        dark: true,
      );
      await tester.tap(find.text('Aktor'));
      await tester.pumpAndSettle();
      final tiles = find.byType(ActorRankTile);
      final first = tester.getTopLeft(tiles.at(0));
      final second = tester.getTopLeft(tiles.at(1));
      final third = tester.getTopLeft(tiles.at(2));
      if (width < 720) {
        expect(second.dy, greaterThan(first.dy));
      } else {
        expect(second.dy, first.dy);
        expect(second.dx, greaterThan(first.dx));
        if (width >= 1160) expect(third.dy, first.dy);
      }
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('Field aktor panjang dan avatar gagal degradasi normal di layar sempit dengan font diperbesar', (tester) async {
    tester.view.physicalSize = const Size(320, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(1.8)),
          child: Scaffold(
            body: ActorRankTile(
              entry: RankEntry(
                rank: 123,
                actorId: 'long',
                actor: 'Nama Aktor Sangat Panjang Untuk Uji Degradasi Tampilan' * 5,
                score: '1234567890万人气' * 4,
                avatarUrl: 'https://example.invalid/missing-avatar.jpg',
                details: <String>['很长的作品数量说明' * 10, ' '],
                intro: '作品：《超长剧名》' * 20,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.person_rounded), findsOneWidget);
    expect(find.byType(ActorRankTile), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Ganti kategori mempertahankan navigasi tapi tidak menampilkan konten kategori sebelumnya', (tester) async {
    final repository = _RankRepository();
    await _pump(tester, repository);
    await tester.tap(find.text('Aktor'));
    await tester.pumpAndSettle();
    repository.pending = Completer<RankPage>();
    await tester.tap(find.text('Semua'));
    await tester.pump();
    expect(find.text('Aktor A'), findsNothing);
    expect(find.text('Aktor'), findsOneWidget);
    repository.pending!.complete(repository.page('all', 'all_hot'));
    await tester.pumpAndSettle();
    expect(_boardTabs(tester).selectedIndex, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Respons yang datang terlambat setelah ganti cepat tidak menimpa kategori saat ini', (tester) async {
    final repository = _RankRepository();
    await _pump(tester, repository);
    final actorRequest = Completer<RankPage>();
    repository.pendingByContent['actor'] = actorRequest;
    await tester.tap(find.text('Aktor'));
    await tester.pump();
    await tester.tap(find.text('Semua'));
    await tester.pumpAndSettle();
    actorRequest.complete(repository.page('actor', 'actor_hot'));
    await tester.pumpAndSettle();
    expect(find.text('Aktor A'), findsNothing);
    expect(_boardTabs(tester).labels[_boardTabs(tester).selectedIndex], 'Peringkat Terpopuler');
    expect(repository.calls.last, ('all', ''));
    expect(tester.takeException(), isNull);
  });

  testWidgets('Permintaan kategori gagal bisa di-retry dan tidak melompat balik ke kategori lama', (tester) async {
    final repository = _RankRepository();
    await _pump(tester, repository);
    repository.fail = true;
    await tester.tap(find.text('Aktor'));
    await tester.pumpAndSettle();
    expect(find.text('Gagal memuat peringkat'), findsOneWidget);
    repository.fail = false;
    await tester.tap(find.text('Muat Ulang'));
    await tester.pumpAndSettle();
    expect(find.text('Aktor A'), findsOneWidget);
    expect(repository.calls.last, ('actor', ''));
    expect(tester.takeException(), isNull);
  });
}
