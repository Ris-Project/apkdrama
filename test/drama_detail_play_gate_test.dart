import 'dart:async';

import 'package:apexduanju/data/remote/openhongguo_service.dart';
import 'package:apexduanju/data/repository/mock_repositories.dart';
import 'package:apexduanju/data/repository/repositories.dart';
import 'package:apexduanju/models/drama.dart';
import 'package:apexduanju/models/playback.dart';
import 'package:apexduanju/providers/data_providers.dart';
import 'package:apexduanju/screens/drama_detail_screen.dart';
import 'package:apexduanju/screens/player_screen.dart';
import 'package:apexduanju/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Perilaku "Putar sekarang" saat baru masuk halaman detail dan episode belum kembali.
///
/// Pada saat seperti itu jumlah episode di kartu daftar mungkin masih 0, langsung masuk halaman putar akan di-fallback "belum tayang"
/// tertahan, memunculkan pesan yang tidak sesuai fakta. Halaman detail diubah menunggu episode dulu (lazy load sebelum memutar):
/// Selama menunggu tombol dinonaktifkan, hanya bila gagal atau memang kosong baru diberi petunjuk.
void main() {
  // Saat daftar kartu belum mendapatkan jumlah episode: episodes adalah 0.
  const Drama pendingDrama = Drama(
    id: 'pending-drama',
    title: '待加载短剧',
    kind: '短剧',
    category: '都市',
    tags: <String>['都市'],
    episodes: 0,
    rating: 0,
    viewers: '',
    description: 'Detail dan episode keduanya masih di jalan.',
    coverColors: <Color>[
      Color(0xFF2B1E3A),
      Color(0xFF4B3560),
      Color(0xFF7A5C8F),
    ],
    episodeTitles: <String>[],
  );

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  Future<void> pumpDetail(
    WidgetTester tester, {
    required PlaybackRepository playback,
  }) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          catalogRepositoryProvider.overrideWithValue(MockCatalogRepository()),
          playbackRepositoryProvider.overrideWithValue(playback),
        ],
        child: MaterialApp(
          theme: AppTheme.dark,
          home: const DramaDetailScreen(drama: pendingDrama),
        ),
      ),
    );
    await tester.pump();
  }

  testWidgets('Episode belum kembali ketuk putar akan menunggu dulu, tidak salah melaporkan belum tayang', (WidgetTester tester) async {
    final Completer<List<EpisodeInfo>> pending =
        Completer<List<EpisodeInfo>>();
    await pumpDetail(
      tester,
      playback: _PendingPlaybackRepository(pending.future),
    );
    // Setelah detail terkumpul (mock 300ms) disimpan, episode masih menunggu.
    await tester.pump(const Duration(milliseconds: 350));

    await tester.tap(find.text('Putar Sekarang'));
    await tester.pump();

    expect(find.text('Menyiapkan pemutaran…'), findsOneWidget);
    expect(find.text('Drama ini belum tayang, segera hadir'), findsNothing);

    // Tidak ada episode: tampilkan belum tayang, dan jangan masuk ke halaman pemutaran.
    pending.complete(const <EpisodeInfo>[]);
    await tester.pumpAndSettle();
    expect(find.text('Drama ini belum tayang, segera hadir'), findsOneWidget);
    expect(find.byType(PlayerScreen), findsNothing);
  });

  testWidgets('Gagal memuat episode memberi info error dan tetap di halaman detail', (WidgetTester tester) async {
    await pumpDetail(tester, playback: _FailingPlaybackRepository());
    await tester.pump(const Duration(milliseconds: 350));

    await tester.tap(find.text('Putar Sekarang'));
    await tester.pump();
    // Provider episode akan mencoba dua kali singkat, sebelum menyerahkan kesalahan ke pintu masuk pemutaran.
    await tester.pump(const Duration(milliseconds: 700));
    await tester.pump(const Duration(milliseconds: 700));
    await tester.pumpAndSettle();

    expect(find.text('Konten gagal diambil untuk sementara, coba lagi nanti'), findsOneWidget);
    expect(find.byType(PlayerScreen), findsNothing);
    // Setelah kegagalan, tombol dikembalikan dapat diklik, tidak terjebak di 'Menyiapkan'.
    expect(find.text('Putar Sekarang'), findsOneWidget);
  });
}

/// Permintaan episode tidak pernah kembali: mensimulasikan jendela saat baru masuk halaman detail.
class _PendingPlaybackRepository extends MockPlaybackRepository {
  _PendingPlaybackRepository(this.future);

  final Future<List<EpisodeInfo>> future;

  @override
  Future<List<EpisodeInfo>> episodes(String seriesId) => future;
}

/// Permintaan episode langsung gagal: memverifikasi teks error dan pemulihan tombol.
class _FailingPlaybackRepository extends MockPlaybackRepository {
  @override
  Future<List<EpisodeInfo>> episodes(String seriesId) async {
    throw const ApiException(
      code: 'ANONYMOUS_LIMITED',
      message: 'empty result',
      retryable: true,
    );
  }
}
