import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openhongguo/openhongguo.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:apexduanju/data/remote/openhongguo_service.dart';
import 'package:apexduanju/data/repository/repositories.dart';
import 'package:apexduanju/data/repository/sdk_repositories.dart';
import 'package:apexduanju/models/catalog.dart';
import 'package:apexduanju/models/drama.dart';
import 'package:apexduanju/providers/data_providers.dart';
import 'package:apexduanju/services/diagnostic_log.dart';
import 'package:apexduanju/services/net_diagnostics.dart';
import 'package:apexduanju/services/runtime_config.dart';
import 'package:apexduanju/services/webdav_client.dart';
import 'package:apexduanju/services/watch_sync_service.dart';

/// Hanya mengimplementasikan metode yang akan dipanggil repository, sisanya di-fallback lewat noSuchMethod.
class _FakeClient implements OpenhongguoClient {
  bool episodesFail = false;
  bool filterEmpty = false;

  @override
  Future<ShortFilterPage> shortFilter([
    ShortFilterQuery query = const ShortFilterQuery(),
  ]) async {
    if (filterEmpty) {
      throw OpenhongguoException(
        ErrorCode.contentUnavailable,
        'content unavailable',
      );
    }
    return const ShortFilterPage();
  }

  @override
  Future<PagedResult<Episode>> listEpisodes(
    String seriesId, [
    EpisodeOptions options = const EpisodeOptions(),
  ]) async {
    if (episodesFail) {
      throw OpenhongguoException(
        ErrorCode.transport,
        '网络抖动',
        retryable: true,
      );
    }
    return PagedResult<Episode>(
      items: <Episode>[
        Episode(id: '$seriesId-ep1', number: 1),
      ],
      cursor: '',
      hasMore: false,
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

class _FakeService implements OpenhongguoService {
  _FakeService(this._client);

  final _FakeClient _client;

  @override
  Future<OpenhongguoClient> client() async => _client;

  @override
  Future<void> resetDevice() async {}

  @override
  Future<void> release() async {}
}

class _ThrowingRepo implements CatalogRepository {
  @override
  Future<DramaPage> discoverFeed(String channelLabel, {String cursor = ''}) {
    throw const ApiException(
      code: 'TRANSPORT',
      message: 'transport failure',
      retryable: true,
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

class _EmptyRepo implements CatalogRepository {
  @override
  Future<DramaPage> discoverFeed(String channelLabel, {String cursor = ''}) {
    return Future<DramaPage>.value(
      const DramaPage(items: <Drama>[], cursor: '', hasMore: false),
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

Future<String> _report() => DiagnosticLog.instance.buildReport(
      appVersion: 'test',
      platform: 'test',
      osVersion: 'test',
    );

const MethodChannel _pathProviderChannel = MethodChannel(
  'plugins.flutter.io/path_provider',
);

void main() {
  late Directory directory;

  setUp(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    directory = await Directory.systemTemp.createTemp('net_diag_test');
    // Cache direktori singleton menunjuk ke direktori temporary, flush/laporan bisa berjalan nyata di test.
    TestWidgetsFlutterBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_pathProviderChannel, (
      MethodCall call,
    ) async => directory.path);
  });

  tearDown(() async {
    await DiagnosticLog.instance.flush();
    TestWidgetsFlutterBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_pathProviderChannel, null);
    await directory.delete(recursive: true);
  });

  test('Kode error ApiException dipetakan menjadi enum log', () {
    expect(netErrorKindFromApiCode('TRANSPORT'), NetErrorKind.transport);
    expect(
      netErrorKindFromApiCode('ANONYMOUS_LIMITED'),
      NetErrorKind.anonymousLimited,
    );
    expect(netErrorKindFromApiCode('DEVICE_REJECTED'), NetErrorKind.deviceRejected);
    expect(netErrorKindFromApiCode('SIGNER_UNAVAILABLE'), NetErrorKind.signerUnavailable);
    expect(netErrorKindFromApiCode('SOMETHING_NEW'), NetErrorKind.unknown);
  });

  test('Tipe pengecualian berbeda dipetakan ke field log yang sesuai', () async {
    recordNetError(
      op: NetOp.sync,
      error: const WebDavException('拒绝访问', statusCode: 401),
    );
    recordNetError(
      op: NetOp.sync,
      error: const WatchSyncFormatException('文档无法解析'),
    );
    recordNetError(
      op: NetOp.resolve,
      error: const ApiException(
        code: 'RATE_LIMITED',
        message: '',
        retryable: true,
      ),
    );
    final String report = await _report();
    expect(
      report,
      contains('net_error op=sync kind=webdav retryable=true status=401'),
    );
    expect(report, contains('net_error op=sync kind=format retryable=false'));
    expect(
      report,
      contains('net_error op=resolve kind=rateLimited retryable=true'),
    );
  });

  test('Kegagalan repo SDK mencatat operasi dan kode error', () async {
    final _FakeClient client = _FakeClient()..episodesFail = true;
    final SdkPlaybackRepository repo = SdkPlaybackRepository(
      service: _FakeService(client),
      resolveBackoff: const <Duration>[],
    );
    await expectLater(repo.episodes('s1'), throwsA(isA<ApiException>()));
    final String report = await _report();
    expect(
      report,
      contains('net_error op=episodes kind=transport retryable=true'),
    );
  });

  test('First screen filter kosong menjadi halaman kosong dan tercatat empty_page', () async {
    final _FakeClient client = _FakeClient()..filterEmpty = true;
    final SdkCatalogRepository repo = SdkCatalogRepository(
      service: _FakeService(client),
    );
    final DramaPage page = await repo.filter();
    expect(page.items, isEmpty);
    expect(page.hasMore, isFalse);
    final String report = await _report();
    expect(report, contains('empty_page op=filter'));
  });

  test('Fallback gagal feed Beranda tercatat feed_fallback', () async {
    final ProviderContainer container = ProviderContainer(
      overrides: [catalogRepositoryProvider.overrideWithValue(_ThrowingRepo())],
    );
    addTearDown(container.dispose);
    final HomeFeed feed = await container.read(
      homeFeedProvider(const HomeFeedKey('推荐')).future,
    );
    expect(feed.isFallback, isTrue);
    final String report = await _report();
    expect(report, contains('feed_fallback kind=transport'));
  });

  test('Feed Beranda daftar kosong degradasi tercatat kind=empty', () async {
    final ProviderContainer container = ProviderContainer(
      overrides: [catalogRepositoryProvider.overrideWithValue(_EmptyRepo())],
    );
    addTearDown(container.dispose);
    final HomeFeed feed = await container.read(
      homeFeedProvider(const HomeFeedKey('推荐')).future,
    );
    expect(feed.isFallback, isTrue);
    final String report = await _report();
    expect(report, contains('feed_fallback kind=empty'));
  });

  test('Gagal menarik runtime.json tercatat ok=false', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await RuntimeConfig.refreshNow(fetch: (Uri uri) async => null);
    final String report = await _report();
    expect(report, contains('runtime_config ok=false'));
  });

  test('Sukses menarik runtime.json tercatat ok=true', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await RuntimeConfig.refreshNow(
      fetch: (Uri uri) async => '{"signer":{"url":"https://sig.example"}}',
    );
    final String report = await _report();
    expect(report, contains('runtime_config ok=true'));
  });
}
