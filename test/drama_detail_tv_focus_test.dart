import 'package:apexduanju/data/mock_data.dart';
import 'package:apexduanju/models/playback.dart';
import 'package:apexduanju/models/series_detail.dart';
import 'package:apexduanju/theme/app_theme.dart';
import 'package:apexduanju/widgets/drama_detail_desktop_body.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// Penyerahan hierarki remote TV di halaman detail: musim → (rentang cepat) → grid pilih episode.
///
/// ≤30 episode hanya satu halaman, bar rentang tidak dirender; saat itu bar musim dengan ↓ wajib langsung jatuh ke grid pilih episode,
/// Kalau tidak fokus diserahkan ke node yang tidak menempel di tree, tombol ditelan, remote TV macet di bar musim.
void main() {
  List<EpisodeInfo> makeEpisodes(int count) {
    return <EpisodeInfo>[
      for (int i = 1; i <= count; i++)
        EpisodeInfo(
          id: '${mockHero.id}-ep$i',
          seriesId: mockHero.id,
          number: i,
          title: '第$i集',
          playable: true,
        ),
    ];
  }

  List<SeasonInfo> makeSeasons(int count) {
    return <SeasonInfo>[
      for (int i = 1; i <= count; i++)
        SeasonInfo(
          seriesId: '${mockHero.id}-s$i',
          title: '第$i季',
          index: i,
          episodeCount: 12,
        ),
    ];
  }

  Future<void> pumpBody(
    WidgetTester tester, {
    required int episodeCount,
    required int seasonCount,
    double width = 1280,
  }) async {
    tester.view.physicalSize = Size(width, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark,
        home: Scaffold(
          body: SingleChildScrollView(
            child: DramaDetailDesktopBody(
              drama: mockHero,
              isFavorite: false,
              onToggleFavorite: () {},
              episodes: makeEpisodes(episodeCount),
              isLoadingEpisodes: false,
              fallbackEpisodes: episodeCount,
              selectedEpisode: 1,
              onSelectEpisode: (_) {},
              seasons: makeSeasons(seasonCount),
              selectedSeasonIndex: 0,
              onSelectSeason: (_) {},
              onPlay: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  /// Ambil node fokus yang benar-benar efektif untuk kontrol.
  ///
  /// Tidak bisa membaca `focusNode` dari widget `Focus`: InkWell tidak mengirim node, itu null,
  /// Node sebenarnya dibuat oleh internal Focus itu sendiri. [Focus.of] yang didapatkan adalah yang tersebut.
  FocusNode? nodeOf(WidgetTester tester, Finder finder) {
    final Iterable<Element> matches = finder.evaluate();
    if (matches.isEmpty) {
      return null;
    }
    return Focus.of(matches.first);
  }

  Future<void> focusOn(WidgetTester tester, Finder finder) async {
    final FocusNode? node = nodeOf(tester, finder);
    expect(node, isNotNull, reason: 'Tidak menemukan node yang bisa difokuskan');
    node!.requestFocus();
    await tester.pump();
    expect(node.hasFocus, isTrue);
  }

  bool hasFocus(WidgetTester tester, Finder finder) =>
      nodeOf(tester, finder)?.hasFocus ?? false;

  testWidgets('Musim pendek (≤30 episode) bar musim dengan ↓ langsung jatuh ke episode pertama', (WidgetTester tester) async {
    await pumpBody(tester, episodeCount: 12, seasonCount: 1);

    // Hanya satu halaman: batas interval tidak boleh muncul.
    expect(find.text('1-30'), findsNothing);
    await focusOn(tester, find.text('Musim 1'));
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();

    expect(
      hasFocus(
        tester,
        find.descendant(of: find.byType(GridView), matching: find.text('1')),
      ),
      isTrue,
      reason: '↓ harus menyerahkan fokus ke episode pertama grid pilih episode, bukan bar rentang yang tidak ada',
    );
    await tester.pumpAndSettle();
  });

  testWidgets('Musim panjang (>30 episode) bar musim ↓ dulu ke bar rentang, ↓ lagi ke episode pertama', (WidgetTester tester) async {
    await pumpBody(tester, episodeCount: 45, seasonCount: 2);

    expect(find.text('1-30'), findsOneWidget);

    await focusOn(tester, find.text('Musim 1'));
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    expect(
      hasFocus(tester, find.text('1-30')),
      isTrue,
      reason: 'Ada bar rentang: ↓ diserahkan dulu ke bar rentang',
    );

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    expect(
      hasFocus(
        tester,
        find.descendant(of: find.byType(GridView), matching: find.text('1')),
      ),
      isTrue,
      reason: 'Bar rentang ↓ menyerahkan ke episode pertama halaman saat ini',
    );
    await tester.pumpAndSettle();
  });

  testWidgets('Setelah ganti musik, ↓ tetap bisa jatuh ke episode pertama musim baru', (WidgetTester tester) async {
    await pumpBody(tester, episodeCount: 12, seasonCount: 2);

    await focusOn(tester, find.text('Musim 2'));
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();

    expect(
      hasFocus(
        tester,
        find.descendant(of: find.byType(GridView), matching: find.text('1')),
      ),
      isTrue,
    );
    await tester.pumpAndSettle();
  });

  /// Jika jumlah musim banyak dan lebar sempit, panel musim akan dilipat menjadi dropdown 'Seri Musim Banyak', yang saat dibuka menampilkan grid kartu musim.
  /// Grid yang dilipat harus bisa diakses dengan tombol panah: lapisan luar _DownTo tidak boleh mengambil ↓ di dalam grid.
  /// Kartu musim (satu di grid); ada teks dengan nama sama di judul yang dilipat, harus dikecualikan.
  /// Setelah dilipat, ada dua GridView dalam tree: grid kartu musim di depan, grid episode di belakang.
  Finder seasonCard(int index) => find.descendant(
    of: find.byType(GridView).first,
    matching: find.text('第$index季'),
  );

  bool anySeasonFocused(WidgetTester tester, int count) {
    for (int i = 1; i <= count; i++) {
      if (hasFocus(tester, seasonCard(i))) {
        return true;
      }
    }
    return false;
  }

  Finder episodeFirst() => find.descendant(
    of: find.byType(GridView).last,
    matching: find.text('1'),
  );

  Future<void> expandSeasonBar(WidgetTester tester) async {
    await tester.tap(find.text('Multi Musim'));
    await tester.pumpAndSettle();
    expect(find.text('第8季'), findsOneWidget, reason: 'Setelah dibuka harus terlihat grid kartu musim');
  }

  testWidgets('Setelah bar musim terlipat dibuka, ↓ dari judul jatuh ke grid kartu musim, bukan pembagian episode', (
    WidgetTester tester,
  ) async {
    await pumpBody(
      tester,
      episodeCount: 12,
      seasonCount: 8,
      width: 1000,
    );
    await expandSeasonBar(tester);

    await focusOn(tester, find.text('Multi Musim'));
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();

    expect(anySeasonFocused(tester, 8), isTrue, reason: '↓ harus masuk ke grid kartu musim');
    expect(hasFocus(tester, episodeFirst()), isFalse);
    await tester.pumpAndSettle();
  });

  testWidgets('Di grid kartu musim yang terbuka, tombol arah tidak direbut _DownTo dari luar untuk pembagian episode', (
    WidgetTester tester,
  ) async {
    await pumpBody(
      tester,
      episodeCount: 12,
      seasonCount: 8,
      width: 1000,
    );
    await expandSeasonBar(tester);

    await focusOn(tester, seasonCard(1));
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();

    expect(
      anySeasonFocused(tester, 8),
      isTrue,
      reason: '↓ di dalam grid tetap harus bergerak antar kartu musim',
    );
    expect(
      hasFocus(tester, episodeFirst()),
      isFalse,
      reason: 'Tidak boleh lompat ke grid pembagian episode',
    );
    await tester.pumpAndSettle();
  });
}
