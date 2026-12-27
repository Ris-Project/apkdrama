import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:apexduanju/data/local/watch_store.dart';
import 'package:apexduanju/providers/sync_providers.dart';
import 'package:apexduanju/providers/watch_providers.dart';
import 'package:apexduanju/services/watch_sync_document.dart';
import 'package:apexduanju/services/watch_sync_service.dart';
import 'package:apexduanju/services/webdav_client.dart';
import 'package:apexduanju/services/webdav_sync_settings.dart';

WatchSnapshot _entry(
  String id, {
  int episode = 1,
  int progress = 0,
  int at = 0,
}) {
  return WatchSnapshot(
    seriesId: id,
    title: 'Drama$id',
    category: '都市',
    kind: '短剧',
    episodes: 80,
    coverUrl: '',
    coverColorsSeed: 'seed-$id',
    lastEpisodeNumber: episode,
    lastEpisodeTitle: '第$episode集',
    progressSeconds: progress,
    durationSeconds: 120,
    lastWatchAt: at,
  );
}

SyncDocument _doc({
  List<WatchSnapshot> history = const <WatchSnapshot>[],
  List<WatchSnapshot> favorites = const <WatchSnapshot>[],
  Map<String, int> deletedHistory = const <String, int>{},
  Map<String, int> deletedFavorites = const <String, int>{},
}) {
  return SyncDocument(
    history: history,
    favorites: favorites,
    deletedHistory: deletedHistory,
    deletedFavorites: deletedFavorites,
  );
}

/// WebDAV versi memori: hanya mensimulasikan file yang disinkronkan.
class _FakeWebDavClient extends WebDavClient {
  _FakeWebDavClient()
    : super(
        config: const WebDavConfig(
          serverUrl: WebDavConfig.defaultServerUrl,
          username: 'u',
          password: 'p',
        ),
      );

  String? content;
  int uploadCount = 0;

  /// ETag yang kuat dari cloud saat ini; null berarti server tidak menyediakannya.
  String? etag;

  /// Beberapa pengembalian upload berikutnya akan mengembalikan 412 (simulasi perangkat lain menulis lebih dulu).
  int pendingConflicts = 0;

  /// Saat 412 terjadi,  simulasi 'perangkat itu sudah menulis konten baru'.
  void Function()? onConflict;

  /// Hook simulasi untuk penulisan lokal berlanjut selama proses unggah.
  Future<void> Function()? duringUpload;

  @override
  Future<WebDavFile> downloadFile() async => (content: content, etag: etag);

  @override
  Future<String?> download() async => content;

  @override
  Future<void> upload(String content, {WebDavFile? basedOn}) async {
    if (pendingConflicts > 0) {
      pendingConflicts--;
      onConflict?.call();
      throw const WebDavException('版本冲突', statusCode: 412);
    }
    await duringUpload?.call();
    this.content = content;
    uploadCount++;
    etag = '"v$uploadCount"';
  }

  @override
  Future<void> ensureDirectory() async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('Data simulasi Linux tidak mengaktifkan sinkronisasi WebDAV', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    try {
      SharedPreferences.setMockInitialValues(<String, Object>{
        WebDavSyncSettings.serverKey: 'http://127.0.0.1:1/',
        WebDavSyncSettings.usernameKey: 'user',
        WebDavSyncSettings.passwordKey: 'password',
        WebDavSyncSettings.modeKey: SyncMode.onChange.name,
      });
      int storeReads = 0;
      final container = ProviderContainer.test(
        overrides: [
          watchStoreProvider.overrideWith((ref) async {
            storeReads++;
            return WatchStore.load();
          }),
        ],
      );
      final state = await container.read(webDavSyncProvider.future);
      final sync = container.read(webDavSyncProvider.notifier);
      sync.checkAutoSync();
      expect(state.isConfigured, isFalse);
      expect(await sync.syncNow(), 'Segera hadir');
      expect(await sync.syncNow(manual: false), 'Segera hadir');
      await expectLater(
        sync.testConnection(
          const WebDavConfig(
            serverUrl: 'http://127.0.0.1:1/',
            username: 'user',
            password: 'password',
          ),
        ),
        throwsA(isA<WebDavException>().having((e) => e.message, 'message', 'Segera hadir')),
      );
      expect(storeReads, 0);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(WebDavSyncSettings.usernameKey), 'user');
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  group('mergeSyncDocuments', () {
    // Makam dipertahankan 180 hari, timestamp tes harus mendekati waktu sekarang, atau akan dianggap makam kadaluarsa dan dibersihkan.
    final int base = DateTime.now().millisecondsSinceEpoch;

    test('same series keeps the newer progress', () {
      final SyncDocument merged = mergeSyncDocuments(
        _doc(
          history: <WatchSnapshot>[
            _entry('a', episode: 3, progress: 30, at: base - 1000),
          ],
        ),
        _doc(
          history: <WatchSnapshot>[
            _entry('a', episode: 8, progress: 88, at: base),
          ],
        ),
      );
      expect(merged.history.single.lastEpisodeNumber, 8);
      expect(merged.history.single.progressSeconds, 88);
    });

    test('Placeholder mulai memutar tidak menjerabatkan progres episode sama di perangkat lain ke 0', () {
      // local adalah perangkat baru dimulai (progress=0 tapi waktu berubah), remote adalah perangkat sedang ditengah.
      final SyncDocument merged = mergeSyncDocuments(
        _doc(
          history: <WatchSnapshot>[
            _entry('a', episode: 5, progress: 0, at: base),
          ],
        ),
        _doc(
          history: <WatchSnapshot>[
            _entry('a', episode: 5, progress: 90, at: base - 1000),
          ],
        ),
      );
      expect(merged.history.single.lastEpisodeNumber, 5);
      expect(merged.history.single.progressSeconds, 90);
      expect(merged.history.single.lastWatchAt, base);
    });

    test('Lintas musim tetap menurut catatan yang lebih baru, tidak tertahan aturan merge', () {
      final SyncDocument merged = mergeSyncDocuments(
        _doc(
          history: <WatchSnapshot>[
            _entry('a', episode: 6, progress: 0, at: base),
          ],
        ),
        _doc(
          history: <WatchSnapshot>[
            _entry('a', episode: 5, progress: 90, at: base - 1000),
          ],
        ),
      );
      expect(merged.history.single.lastEpisodeNumber, 6);
      expect(merged.history.single.progressSeconds, 0);
    });

    test('tombstone newer than the record removes it', () {
      final SyncDocument merged = mergeSyncDocuments(
        _doc(history: <WatchSnapshot>[_entry('a', at: base - 1000)]),
        _doc(deletedHistory: <String, int>{'a': base}),
      );
      expect(merged.history, isEmpty);
      expect(merged.deletedHistory['a'], base);
    });

    test('watching again after deletion revives the record', () {
      final SyncDocument merged = mergeSyncDocuments(
        _doc(
          history: <WatchSnapshot>[_entry('a', episode: 5, at: base)],
          deletedHistory: <String, int>{'a': base - 1000},
        ),
        _doc(deletedHistory: <String, int>{'a': base - 1000}),
      );
      expect(merged.history.single.lastEpisodeNumber, 5);
      expect(merged.deletedHistory.containsKey('a'), isFalse);
    });

    test('favorite deletion propagates, local favorite kept otherwise', () {
      final SyncDocument merged = mergeSyncDocuments(
        _doc(favorites: <WatchSnapshot>[_entry('keep', at: base - 1000)]),
        _doc(
          favorites: <WatchSnapshot>[
            _entry('keep', at: base - 2000),
            _entry('gone', at: base - 3000),
          ],
          deletedFavorites: <String, int>{'gone': base - 1500},
        ),
      );
      expect(merged.favorites.map((WatchSnapshot e) => e.seriesId), <String>[
        'keep',
      ]);
    });

    test('history is capped at the store limit', () {
      final List<WatchSnapshot> many = <WatchSnapshot>[
        for (int i = 0; i < WatchStore.historyLimit + 5; i++)
          _entry('id$i', at: base + i),
      ];
      final SyncDocument merged = mergeSyncDocuments(
        _doc(history: many),
        SyncDocument.empty(),
      );
      expect(merged.history, hasLength(WatchStore.historyLimit));
      expect(merged.history.first.seriesId, 'id${WatchStore.historyLimit + 4}');
    });
  });

  group('SyncDocument json', () {
    test('round trips entries and tombstones', () {
      final SyncDocument source = _doc(
        history: <WatchSnapshot>[_entry('a', episode: 2, progress: 20, at: 10)],
        favorites: <WatchSnapshot>[_entry('b', at: 20)],
        deletedHistory: <String, int>{'c': 30},
        deletedFavorites: <String, int>{'d': 40},
      );
      final SyncDocument decoded = SyncDocument.fromJsonString(
        source.toJsonString(),
      );
      expect(decoded.contentSignature(), source.contentSignature());
    });

    test('rejects non-object json so sync can abort safely', () {
      expect(
        () => SyncDocument.fromJsonString('[]'),
        throwsA(isA<FormatException>()),
      );
    });

    test('skips invalid entries instead of failing the whole file', () {
      final SyncDocument decoded = SyncDocument.fromJsonString(
        '{"history":[{"seriesId":42},{"seriesId":"ok","lastWatchAt":5}]}',
      );
      expect(decoded.history.single.seriesId, 'ok');
    });
  });

  group('WatchStore tombstones', () {
    test('removeFavorite persists a tombstone across reload', () async {
      final WatchStore store = await WatchStore.load();
      await store.toggleFavorite(_entry('a', at: 10));
      await store.removeFavorite('a');

      final WatchStore reloaded = await WatchStore.load();
      expect(reloaded.favorites(), isEmpty);
      expect(reloaded.deletedFavorites().containsKey('a'), isTrue);
    });

    test('clearHistory tombstones every entry', () async {
      final WatchStore store = await WatchStore.load();
      await store.upsertHistory(_entry('a', at: 1));
      await store.upsertHistory(_entry('b', at: 2));
      await store.clearHistory();

      final WatchStore reloaded = await WatchStore.load();
      expect(reloaded.history(), isEmpty);
      expect(reloaded.deletedHistory().keys.toSet(), <String>{'a', 'b'});
    });

    test('re-watching removes the stale tombstone', () async {
      final WatchStore store = await WatchStore.load();
      await store.upsertHistory(_entry('a', at: 10));
      await store.removeHistory('a');
      await store.upsertHistory(_entry('a', at: 20));
      expect(store.deletedHistory().containsKey('a'), isFalse);
    });
  });

  group('WatchSyncService', () {
    test('first sync uploads local data, second device pulls it', () async {
      final _FakeWebDavClient client = _FakeWebDavClient();

      final WatchStore phone = WatchStore.inMemory(
        history: <WatchSnapshot>[
          _entry('a', episode: 4, progress: 44, at: 100),
        ],
        favorites: <WatchSnapshot>[_entry('b', at: 90)],
      );
      final WatchSyncResult first = await WatchSyncService(
        config: client.config,
        client: client,
      ).sync(phone);
      expect(first.uploaded, isTrue);
      expect(client.uploadCount, 1);

      final WatchStore desktop = WatchStore.inMemory();
      final WatchSyncResult second = await WatchSyncService(
        config: client.config,
        client: client,
      ).sync(desktop);
      expect(second.pulledRecords, 2);
      expect(desktop.history().single.lastEpisodeNumber, 4);
      expect(desktop.favorites().single.seriesId, 'b');
      // Setelah diambil, konten sudah sama dengan di cloud, tidak perlu upload ulang.
      expect(client.uploadCount, 1);
    });

    test('deletion on one device removes the record on the other', () async {
      final _FakeWebDavClient client = _FakeWebDavClient();
      final WatchStore phone = WatchStore.inMemory(
        history: <WatchSnapshot>[_entry('a', at: 100)],
      );
      final WatchStore desktop = WatchStore.inMemory(
        history: <WatchSnapshot>[_entry('a', at: 100)],
      );
      await WatchSyncService(config: client.config, client: client).sync(phone);

      await phone.removeHistory('a');
      await WatchSyncService(config: client.config, client: client).sync(phone);
      await WatchSyncService(
        config: client.config,
        client: client,
      ).sync(desktop);

      expect(phone.history(), isEmpty);
      expect(desktop.history(), isEmpty);
    });

    test('Placeholder mulai memutar setelah sinkron tidak menghapus progres setengah jadi yang dilihat di perangkat lain', () async {
      final _FakeWebDavClient client = _FakeWebDavClient();
      final int now = DateTime.now().millisecondsSinceEpoch;

      // Ponsel: sedang menonton episode 5 90%.
      final WatchStore phone = WatchStore.inMemory(
        history: <WatchSnapshot>[
          _entry('a', episode: 5, progress: 90, at: now - 2000),
        ],
      );
      await WatchSyncService(config: client.config, client: client).sync(phone);

      // Desktop: membuka episode yang sama, tulis progress=0 sebagai placeholder saat mulai.
      final WatchStore desktop = WatchStore.inMemory(
        history: <WatchSnapshot>[_entry('a', episode: 5, progress: 0, at: now)],
      );
      await WatchSyncService(
        config: client.config,
        client: client,
      ).sync(desktop);
      expect(desktop.history().single.progressSeconds, 90);

      // Sinkronisasi ponsel lagi, juga tidak bisa dibawa balik oleh 0 di cloud.
      await WatchSyncService(config: client.config, client: client).sync(phone);
      expect(phone.history().single.progressSeconds, 90);
      expect(phone.history().single.lastEpisodeNumber, 5);
    });

    test('corrupt remote file aborts instead of overwriting', () async {
      final _FakeWebDavClient client = _FakeWebDavClient()
        ..content = '{ this is not json';
      final WatchStore store = WatchStore.inMemory(
        history: <WatchSnapshot>[_entry('a', at: 100)],
      );
      await expectLater(
        WatchSyncService(config: client.config, client: client).sync(store),
        throwsA(isA<WatchSyncFormatException>()),
      );
      expect(client.uploadCount, 0);
      expect(store.history(), hasLength(1));
    });

    test('localOverwrite replaces the cloud file with local data', () async {
      final _FakeWebDavClient client = _FakeWebDavClient()
        ..content = _doc(
          history: <WatchSnapshot>[_entry('remote-only', at: 200)],
          favorites: <WatchSnapshot>[_entry('remote-fav', at: 200)],
        ).toJsonString();
      final WatchStore store = WatchStore.inMemory(
        history: <WatchSnapshot>[_entry('local', at: 100)],
      );

      final WatchSyncResult result = await WatchSyncService(
        config: client.config,
        strategy: SyncStrategy.localOverwrite,
        client: client,
      ).sync(store);

      expect(result.uploaded, isTrue);
      expect(result.pulledRecords, 0);
      final SyncDocument remote = SyncDocument.fromJsonString(client.content!);
      expect(remote.history.map((WatchSnapshot e) => e.seriesId), <String>[
        'local',
      ]);
      expect(remote.favorites, isEmpty);
      // Data lokal tidak ditimpa oleh konten cloud.
      expect(store.history().single.seriesId, 'local');
    });

    test('localOverwrite skips upload when cloud already matches', () async {
      final _FakeWebDavClient client = _FakeWebDavClient();
      final WatchStore store = WatchStore.inMemory(
        history: <WatchSnapshot>[_entry('a', at: 100)],
      );
      final WatchSyncService service = WatchSyncService(
        config: client.config,
        strategy: SyncStrategy.localOverwrite,
        client: client,
      );

      await service.sync(store);
      await service.sync(store);
      expect(client.uploadCount, 1);
    });

    test('Perangkat lain menulis lebih dulu (412): merge ulang, tidak menimpa catatannya', () async {
      final _FakeWebDavClient client = _FakeWebDavClient()
        ..content = _doc(history: <WatchSnapshot>[_entry('phone', at: 200)])
            .toJsonString()
        ..etag = '"e1"'
        ..pendingConflicts = 1;
      client.onConflict = () {
        // Perangkat yang menulis lagi menulis satu catatan, versi cloud ikut maju.
        final SyncDocument cloud = SyncDocument.fromJsonString(client.content!);
        client.content = _doc(
          history: <WatchSnapshot>[...cloud.history, _entry('other', at: 300)],
        ).toJsonString();
        client.etag = '"e2"';
      };

      final WatchStore desktop = WatchStore.inMemory(
        history: <WatchSnapshot>[_entry('desktop', at: 100)],
      );
      final WatchSyncResult result = await WatchSyncService(
        config: client.config,
        client: client,
      ).sync(desktop);

      expect(result.uploaded, isTrue);
      expect(
        desktop.history().map((WatchSnapshot e) => e.seriesId).toSet(),
        <String>{'desktop', 'phone', 'other'},
      );
      // Catatan di sisi lain tetap di cloud, tidak ditimpa oleh perangkat ini.
      final SyncDocument cloud = SyncDocument.fromJsonString(client.content!);
      expect(
        cloud.history.map((WatchSnapshot e) => e.seriesId).toSet(),
        <String>{'desktop', 'phone', 'other'},
      );
    });

    test('Konflik melewati batas retry menyerahkan error ke layer atas', () async {
      final _FakeWebDavClient client = _FakeWebDavClient()
        ..content = _doc(history: <WatchSnapshot>[_entry('phone', at: 200)])
            .toJsonString()
        ..etag = '"e1"'
        ..pendingConflicts = 5;
      final WatchStore store = WatchStore.inMemory(
        history: <WatchSnapshot>[_entry('desktop', at: 100)],
      );

      await expectLater(
        WatchSyncService(config: client.config, client: client).sync(store),
        throwsA(
          isA<WebDavException>().having(
            (WebDavException e) => e.statusCode,
            'statusCode',
            412,
          ),
        ),
      );
      expect(client.uploadCount, 0);
    });

    test('Progres yang ditulis baru selama upload tidak akan dikembalikan ke nilai lama sebelum upload', () async {
      final _FakeWebDavClient client = _FakeWebDavClient();
      final WatchStore store = WatchStore.inMemory(
        history: <WatchSnapshot>[
          _entry('a', episode: 1, progress: 10, at: 100),
        ],
      );
      client.duringUpload = () async {
        await store.upsertHistory(
          _entry('a', episode: 3, progress: 66, at: 500),
        );
      };

      await WatchSyncService(config: client.config, client: client).sync(store);

      expect(store.history().single.lastEpisodeNumber, 3);
      expect(store.history().single.progressSeconds, 66);
    });
  });

  group('WebDavSyncSettings', () {
    test('migrates the legacy default remote dir', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        WebDavSyncSettings.remoteDirKey: WebDavConfig.legacyDefaultRemoteDir,
      });
      final WebDavSyncSettings settings = await WebDavSyncSettings.load();
      expect(settings.config.remoteDir, WebDavConfig.defaultRemoteDir);
      expect(WebDavConfig.defaultRemoteDir, 'ApexDrama');
    });

    test('keeps a custom remote dir untouched', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        WebDavSyncSettings.remoteDirKey: 'my/dramas',
      });
      final WebDavSyncSettings settings = await WebDavSyncSettings.load();
      expect(settings.config.remoteDir, 'my/dramas');
    });

    test('strategy defaults to merge and survives a save', () async {
      final WebDavSyncSettings initial = await WebDavSyncSettings.load();
      expect(initial.strategy, SyncStrategy.merge);

      await initial.copyWith(strategy: SyncStrategy.localOverwrite).save();
      final WebDavSyncSettings reloaded = await WebDavSyncSettings.load();
      expect(reloaded.strategy, SyncStrategy.localOverwrite);
    });
  });
}
