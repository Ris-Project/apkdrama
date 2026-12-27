import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:apexduanju/app_state/category_prefs.dart';
import 'package:apexduanju/data/remote/openhongguo_service.dart';
import 'package:apexduanju/data/repository/repositories.dart';
import 'package:apexduanju/models/catalog.dart';
import 'package:apexduanju/models/drama.dart';
import 'package:apexduanju/providers/data_providers.dart';
import 'package:apexduanju/screens/category_screen.dart';
import 'package:apexduanju/theme/app_theme.dart';
import 'package:apexduanju/widgets/soft_chip.dart';

/// Repo palsu pencatat scene panel dan permintaan filter: id tema scene drama animasi berbeda dari default,
/// Mereproduksi issue #111 (memakai id panel default menyaring drama animasi → hasil kosong).
class _SceneCatalogRepository implements CatalogRepository {
  _SceneCatalogRepository({this.filterError});

  final ApiException? filterError;
  final List<String> panelGenres = <String>[];
  final List<Map<String, List<String>>> filters = <Map<String, List<String>>>[];

  @override
  Future<List<FilterGroupData>> filterPanel({String genre = ''}) async {
    panelGenres.add(genre);
    final bool comic = genre == 'comic_series';
    return <FilterGroupData>[
      const FilterGroupData(
        key: 'genre',
        name: '全部体裁',
        options: <(String, String)>[
          ('真人剧', 'short_play'),
          ('漫剧', 'comic_series'),
        ],
      ),
      FilterGroupData(
        key: 'category_dim_theme',
        name: '全部主题',
        options: comic
            ? const <(String, String)>[
                ('Aksi', 'cate_9281'),
                ('Fantasi', 'cate_6003'),
              ]
            : const <(String, String)>[('Petualangan', 'cate_9163')],
      ),
    ];
  }

  @override
  Future<DramaPage> filter({
    Map<String, List<String>>? selections,
    String cursor = '',
  }) async {
    final ApiException? error = filterError;
    if (error != null) {
      throw error;
    }
    filters.add(selections ?? const <String, List<String>>{});
    return const DramaPage(items: <Drama>[]);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

Future<void> _pumpCategory(
  WidgetTester tester,
  CatalogRepository repository, {
  Size size = const Size(390, 844),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        catalogRepositoryProvider.overrideWithValue(repository),
      ],
      child: MaterialApp(
        theme: AppTheme.light,
        home: const Scaffold(body: CategoryScreen()),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Finder _chip(String label) => find.descendant(
  of: find.byType(SoftChip),
  matching: find.text(label),
);

void main() {
  setUp(() {
    // Preferensi genre adalah notifier global, harus direset di antara penggunaan untuk menghindari kontaminasi silang.
    SharedPreferences.setMockInitialValues(<String, Object>{});
    categoryGenreNotifier.value = '';
  });

  test('Preferensi genre tersimpan dan dipulihkan saat start', () async {
    await saveCategoryGenre('comic_series');
    expect(categoryGenreNotifier.value, 'comic_series');
    // Simulasi restart: setelah nilai memori di-clear, baca kembali dari SharedPreferences.
    categoryGenreNotifier.value = '';
    await loadCategoryPrefs();
    expect(categoryGenreNotifier.value, 'comic_series');
  });

  testWidgets('Saat start memulihkan genre yang terakhir dipilih (drama animasi)', (WidgetTester tester) async {
    categoryGenreNotifier.value = 'comic_series';
    final _SceneCatalogRepository repo = _SceneCatalogRepository();
    await _pumpCategory(tester, repo);

    // Langsung buka panel dan hasil filter berdasarkan comic scene, tidak perlu pengguna mengklik lagi.
    expect(repo.panelGenres, contains('comic_series'));
    expect(repo.filters.last, <String, List<String>>{
      'genre': <String>['comic_series'],
    });
  });

  testWidgets('Ganti ke drama animasi mengambil ulang panel menurut scene dan membuang tema lama', (WidgetTester tester) async {
    final _SceneCatalogRepository repo = _SceneCatalogRepository();
    await _pumpCategory(tester, repo);

    // Buka semua baris filter, pilih dulu panel default 'Petualangan' (cate_9163).
    await tester.tap(find.text('Buka semua filter'));
    await tester.pumpAndSettle();
    await tester.tap(_chip('Petualangan'));
    await tester.pumpAndSettle();
    expect(repo.filters.last['category_dim_theme'], <String>['cate_9163']);

    // Ubah ke drama animasi: panel harus diambil ulang dari comic_series, tema scene lama harus dibersihkan.
    await tester.ensureVisible(_chip('Drama Animasi'));
    await tester.pumpAndSettle();
    await tester.tap(_chip('Drama Animasi'));
    await tester.pumpAndSettle();
    expect(repo.panelGenres, contains('comic_series'));
    expect(repo.filters.last, <String, List<String>>{
      'genre': <String>['comic_series'],
    });

    // Id Fantasi panel baru termasuk scene drama animasi, dipilih dikirim bersama permintaan.
    await tester.tap(_chip('Fantasi'));
    await tester.pumpAndSettle();
    expect(repo.filters.last, <String, List<String>>{
      'genre': <String>['comic_series'],
      'category_dim_theme': <String>['cate_6003'],
    });

    // Pilihan dalam grup: mengganti 'aksi' hanya mengganti tema, tidak melakukan union dengan 'petualangan'.
    await tester.tap(_chip('Aksi'));
    await tester.pumpAndSettle();
    expect(repo.filters.last, <String, List<String>>{
      'genre': <String>['comic_series'],
      'category_dim_theme': <String>['cate_9281'],
    });
    expect(tester.takeException(), isNull);
  });

  testWidgets('Desktop tiap grup berupa dropdown pilihan tunggal, setelah ganti genre tema juga pilihan tunggal', (WidgetTester tester) async {
    final _SceneCatalogRepository repo = _SceneCatalogRepository();
    await _pumpCategory(tester, repo, size: const Size(1064, 681));

    // Sidebar desktop: setiap grup memiliki satu dropdown, tidak lagi menampilkan chips secara horizontal.
    expect(find.byKey(const ValueKey<String>('filter-select-genre')),
        findsOneWidget);
    expect(find.byType(SoftChip), findsNothing);

    await tester.tap(find.byKey(const ValueKey<String>('filter-select-genre')));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey<String>('filter-option-genre-comic_series')),
    );
    await tester.pumpAndSettle();
    expect(repo.panelGenres, contains('comic_series'));
    expect(repo.filters.last, <String, List<String>>{
      'genre': <String>['comic_series'],
    });
    // Genre ditulis ke preferensi antar sesi segera.
    expect(categoryGenreNotifier.value, 'comic_series');

    // Memilih drama animasi di dropdown tema.
    await tester.tap(
      find.byKey(const ValueKey<String>('filter-select-category_dim_theme')),
    );
    await tester.pumpAndSettle();
    await tester
        .tap(find.byKey(const ValueKey<String>(
            'filter-option-category_dim_theme-cate_6003')));
    await tester.pumpAndSettle();
    expect(repo.filters.last, <String, List<String>>{
      'genre': <String>['comic_series'],
      'category_dim_theme': <String>['cate_6003'],
    });
    expect(tester.takeException(), isNull);
  });

  testWidgets('Gagal filter memberi teks menurut kode error, tidak langsung disalahkan ke jaringan', (WidgetTester tester) async {
    await _pumpCategory(
      tester,
      _SceneCatalogRepository(
        filterError: const ApiException(
          code: 'CONTENT_UNAVAILABLE',
          message: 'content unavailable',
          retryable: false,
        ),
      ),
    );
    expect(find.text('Konten sudah dihapus atau belum tersedia'), findsOneWidget);
    expect(find.text('Jaringan bermasalah, periksa koneksi lalu coba lagi'), findsNothing);
  });

  testWidgets('Error jaringan tetap memberi tahu periksa jaringan', (WidgetTester tester) async {
    await _pumpCategory(
      tester,
      _SceneCatalogRepository(
        filterError: const ApiException(
          code: 'TRANSPORT',
          message: 'transport failure',
          retryable: true,
        ),
      ),
    );
    expect(find.text('Jaringan bermasalah, periksa koneksi lalu coba lagi'), findsOneWidget);
  });
}
