import 'package:flutter_test/flutter_test.dart';
import 'package:openhongguo/openhongguo.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:apexduanju/data/remote/openhongguo_service.dart';
import 'package:apexduanju/data/repository/sdk_repositories.dart';
import 'package:apexduanju/models/playback.dart';
import 'package:apexduanju/services/diagnostic_log.dart';
import 'package:apexduanju/services/runtime_config.dart';

/// Hanya mengimplementasikan resolve alamat, pembagian episode dan pelepasan, API lain dianggap tidak pernah dipanggil.
class _StubClient implements OpenhongguoClient {
  _StubClient(this.onResolve);

  final Future<PlaybackResult> Function() onResolve;
  bool released = false;

  @override
  Future<PlaybackResult> resolvePlayback(String episodeId, {String channel = ''}) {
    return onResolve();
  }

  @override
  Future<PagedResult<Episode>> listEpisodes(
    String seriesId, [
    EpisodeOptions options = const EpisodeOptions(),
  ]) async {
    throw _limited();
  }

  @override
  Future<void> release() async {
    released = true;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

/// Satu stream 720p yang bisa didekode.
Future<PlaybackResult> _playable() async => PlaybackResult(
  playback: Playback(
    episodeId: '',
    streams: <VideoStream>[
      VideoStream(
        definition: '720p',
        url: 'https://cdn.example/a.mp4',
        height: 720,
      ),
    ],
  ),
);

/// Layanan tanda tangan tidak bisa dijangkau (timeout koneksi TCP).
Never _signerDown() => throw const OpenhongguoException(
  ErrorCode.signerUnavailable,
  'openhongguo-signer: Post "https://sign.example/feature-hash": dial tcp '
  '203.0.113.10:443: connectex: timed out',
);

/// Server mengembalikan hasil kosong ke perangkat anonim.
Never _limited() =>
    throw const OpenhongguoException(
      ErrorCode.anonymousLimited,
      'anonymous response was empty',
    );

const String _signerUrl = 'https://sign.example';

Future<String> _report() => DiagnosticLog.instance.buildReport(
  appVersion: 'test',
  platform: 'test',
  osVersion: 'test',
);

/// Circuit breaker saat layanan tanda tangan tidak tersedia: sementara kembali ke tanda tangan bawaan, saat cooldown habis otomatis kembali probe.
void main() {
  late DateTime now;
  late List<ClientOptions> created;
  late List<_StubClient> clients;
  late List<Future<PlaybackResult> Function()> plan;

  setUp(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues(<String, Object>{});
    RuntimeConfig.resetForTest();
    RuntimeConfig.signerUrl.value = _signerUrl;
    OpenhongguoService.resetForTest();
    now = DateTime.utc(2026, 12, 16, 15, 46);
    OpenhongguoService.now = () => now;
    OpenhongguoService.retireDelay = Duration.zero;
    created = <ClientOptions>[];
    clients = <_StubClient>[];
    plan = <Future<PlaybackResult> Function()>[];
    OpenhongguoService.createClient = (ClientOptions options) async {
      created.add(options);
      final _StubClient client = _StubClient(plan.removeAt(0));
      clients.add(client);
      return client;
    };
  });

  tearDown(() {
    OpenhongguoService.resetForTest();
    RuntimeConfig.resetForTest();
  });

  /// Tanpa repositori fallback nyata: setiap pengambilan alamat hanya dilakukan sekali.
  SdkPlaybackRepository newRepo() => SdkPlaybackRepository(
    service: OpenhongguoService.instance,
    resolveBackoff: const <Duration>[],
  );

  test('Layanan tanda tangan tidak tersedia memicu penanda degradasi', () {
    expect(OpenhongguoService.signerFallbackActive, isFalse);

    OpenhongguoService.translate(
      const OpenhongguoException(ErrorCode.signerUnavailable, 'signer down'),
    );

    expect(OpenhongguoService.signerFallbackActive, isTrue);
  });

  test('Error lain tidak memicu degradasi', () {
    OpenhongguoService.translate(
      const OpenhongguoException(ErrorCode.transport, 'offline'),
    );

    expect(OpenhongguoService.signerFallbackActive, isFalse);
  });

  test('Setelah segarkan konfigurasi layanan tanda tangan bisa pulih', () {
    OpenhongguoService.activateSignerFallback();
    expect(OpenhongguoService.signerFallbackActive, isTrue);

    OpenhongguoService.clearSignerFallback();

    expect(OpenhongguoService.signerFallbackActive, isFalse);
  });

  test('Event kegagalan layanan tanda tangan membawa tahap gagal, durasi dan lama cooldown', () async {
    OpenhongguoService.translate(
      const OpenhongguoException(
        ErrorCode.signerUnavailable,
        'openhongguo: signer unavailable: openhongguo-signer: Post '
        '"https://sign.example/feature-hash": dial tcp 203.0.113.10:443: '
        'connectex: timed out',
      ),
      elapsed: const Duration(milliseconds: 21064),
    );

    final String report = await _report();

    expect(
      report,
      contains(
        'signer_fallback phase=connect attempt=1 cooldown_s=30 elapsed_ms=21064',
      ),
    );
  });

  test('Kegagalan berulang dalam cooldown tidak menaikkan cooldown', () async {
    const OpenhongguoException failure = OpenhongguoException(
      ErrorCode.signerUnavailable,
      'signer down',
    );
    OpenhongguoService.translate(failure);
    now = now.add(const Duration(seconds: 5));

    OpenhongguoService.translate(failure);

    final String report = await _report();
    expect(report, contains('signer_fallback phase=other attempt=1'));
    expect(report, isNot(contains('attempt=2')));
  });

  test('Client baru setelah layanan tanda tangan gagal memakai tanda tangan bawaan', () async {
    plan.addAll(<Future<PlaybackResult> Function()>[_signerDown, _limited]);
    final SdkPlaybackRepository repo = newRepo();

    await expectLater(repo.resolve('ep1'), throwsA(isA<ApiException>()));
    await expectLater(repo.resolve('ep2'), throwsA(isA<ApiException>()));

    expect(_signerUrl, created[0].signerUrl);
    expect(created[1].signerUrl, isNull);
    expect(OpenhongguoService.signerFallbackActive, isTrue);
  });

  test('Setelah cooldown habis, resolve berikutnya kembali ke layanan tanda tangan, sukses langsung di-reset', () async {
    plan.addAll(<Future<PlaybackResult> Function()>[
      _signerDown,
      _limited,
      _playable,
    ]);
    final SdkPlaybackRepository repo = newRepo();
    await expectLater(repo.resolve('ep1'), throwsA(isA<ApiException>()));
    await expectLater(repo.resolve('ep2'), throwsA(isA<ApiException>()));
    expect(created[1].signerUrl, isNull);

    now = now.add(const Duration(seconds: 30));
    final PlaybackBundle bundle = await repo.resolve('ep3');

    expect(true, bundle.hasPlayableStream);
    expect(_signerUrl, created[2].signerUrl);
    expect(OpenhongguoService.signerFallbackActive, isFalse);
    expect(await _report(), contains('signer_recovered'));
    // Dua klien lama yang diganti sudah dilepaskan.
    await Future<void>.delayed(Duration.zero);
    expect(true, clients[0].released);
    expect(true, clients[1].released);
  });

  test('Selama circuit breaker resolve ditolak, resolve berikutnya lebih awal kembali probe layanan tanda tangan', () async {
    plan.addAll(<Future<PlaybackResult> Function()>[
      _signerDown,
      _limited,
      _playable,
    ]);
    final SdkPlaybackRepository repo = newRepo();
    await expectLater(repo.resolve('ep1'), throwsA(isA<ApiException>()));
    await expectLater(repo.resolve('ep2'), throwsA(isA<ApiException>()));
    expect(OpenhongguoService.signerFallbackActive, isTrue);

    // Masih belum mencapai periode pendinginan 30 detik, tetapi jalan tanda tangan bawaan sudah ditolak.
    now = now.add(const Duration(seconds: 11));
    await repo.resolve('ep3');

    expect(_signerUrl, created[2].signerUrl);
  });

  test('API kategori ditolak tidak memicu probe lebih awal', () async {
    plan.addAll(<Future<PlaybackResult> Function()>[_signerDown]);
    final SdkPlaybackRepository repo = newRepo();
    await expectLater(repo.resolve('ep1'), throwsA(isA<ApiException>()));

    now = now.add(const Duration(seconds: 11));
    await expectLater(repo.episodes('s1'), throwsA(isA<ApiException>()));

    expect(2, created.length);
    expect(created[1].signerUrl, isNull);
    expect(OpenhongguoService.signerFallbackActive, isTrue);
  });

  test('Client lama yang diganti menunggu permintaan berjalan selesai baru dilepas', () async {
    OpenhongguoService.retireDelay = const Duration(seconds: 60);
    plan.addAll(<Future<PlaybackResult> Function()>[_signerDown, _limited]);
    final SdkPlaybackRepository repo = newRepo();

    await expectLater(repo.resolve('ep1'), throwsA(isA<ApiException>()));
    await expectLater(repo.resolve('ep2'), throwsA(isA<ApiException>()));

    expect(false, clients[0].released);
  });
}
