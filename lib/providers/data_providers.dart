import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/local/feed_cache.dart';
import '../data/local/watch_store.dart';
import '../data/repository/mock_repositories.dart';
import '../data/repository/repositories.dart';
import '../data/repository/sdk_repositories.dart';
import '../data/remote/openhongguo_service.dart';
import '../models/catalog.dart';
import '../models/drama.dart';
import '../models/playback.dart';
import '../models/series_detail.dart';
import '../services/net_diagnostics.dart';
import 'watch_providers.dart';

/// 数据源模式：SDK 直连 / mock 演示。
enum DataMode { sdk, mock }

class DataModeNotifier extends Notifier<DataMode> {
  DataModeNotifier({this.initialMode = DataMode.sdk, this.sdkAvailable = true});

  final DataMode initialMode;
  final bool sdkAvailable;

  @override
  DataMode build() => sdkAvailable ? initialMode : DataMode.mock;

  void set(DataMode mode) {
    if (mode == DataMode.sdk && !sdkAvailable) return;
    state = mode;
  }

  void toggle() => set(state == DataMode.sdk ? DataMode.mock : DataMode.sdk);
}

final NotifierProvider<DataModeNotifier, DataMode> dataModeProvider =
    NotifierProvider<DataModeNotifier, DataMode>(DataModeNotifier.new);

final Provider<CatalogRepository> catalogRepositoryProvider =
    Provider<CatalogRepository>((Ref ref) {
  switch (ref.watch(dataModeProvider)) {
    case DataMode.sdk:
      return SdkCatalogRepository(
        watchedSeriesIds: () => _watchedSeriesIds(ref),
      );
    case DataMode.mock:
      return MockCatalogRepository();
  }
});

/// 观看历史里的剧 id：详情页推荐据此把看过的排到后面。
/// 数据层不直接依赖 Riverpod，这里把读取方式注入给仓库。
Set<String> _watchedSeriesIds(Ref ref) {
  final WatchStore? store = ref.read(watchStoreProvider).value;
  if (store == null) {
    return const <String>{};
  }
  return <String>{for (final WatchSnapshot item in store.history()) item.seriesId};
}

final Provider<PlaybackRepository> playbackRepositoryProvider =
    Provider<PlaybackRepository>((Ref ref) {
  switch (ref.watch(dataModeProvider)) {
    case DataMode.sdk:
      return SdkPlaybackRepository();
    case DataMode.mock:
      return MockPlaybackRepository();
  }
});

final Provider<RankRepository> rankRepositoryProvider =
    Provider<RankRepository>((Ref ref) {
  switch (ref.watch(dataModeProvider)) {
    case DataMode.sdk:
      return SdkRankRepository();
    case DataMode.mock:
      return MockRankRepository();
  }
});

/// 榜单页（按 contentId/boardId 缓存不同 Tab）。
final rankPageProvider = FutureProvider.family<RankPage, List<String>>(
  (Ref ref, List<String> ids) {
    return ref
        .watch(rankRepositoryProvider)
        .rankPage(contentId: ids[0], boardId: ids[1]);
  },
);

/// 搜索首页（热搜 + 猜你想搜）。
final searchHomeProvider = FutureProvider<SearchHome>((Ref ref) {
  return ref.watch(catalogRepositoryProvider).searchHome();
});

/// 搜索联想词（输入变化时 debounce 后调用）。
final suggestProvider =
    FutureProvider.family<List<String>, String>((Ref ref, String prefix) {
  return ref.watch(catalogRepositoryProvider).suggest(prefix);
});

/// 搜索结果。
final searchResultProvider =
    FutureProvider.family<SearchPage, String>((Ref ref, String query) {
  return ref.watch(catalogRepositoryProvider).searchPage(query);
});

/// Riverpod 3 默认对失败的 provider 指数退避自动重试。目录类接口已有手动
/// 重试与降级路径，自动重试只会把错误态拖成长时间骨架屏、反复打上游
/// （issue #111 的「38 分钟 30 多条请求」），这里显式关掉。
Duration? _noAutoRetry(int retryCount, Object error) => null;

/// 分类筛选面板。[scene] 为体裁 scene（空 / `short_play` / `comic_series`
/// / `ai_series`）：各 scene 的选项 id 互不通用，按 scene 分别缓存。
final filterPanelProvider =
    FutureProvider.family<List<FilterGroupData>, String>(
  (Ref ref, String scene) {
    return ref.watch(catalogRepositoryProvider).filterPanel(genre: scene);
  },
  retry: _noAutoRetry,
);

/// 把筛选缓存键还原成 selections：`key=v1,v2;key2=v3`（键与值均按字典序
/// 排列，由 CategoryScreen._selectionsKey 生成），加载更多时复用同一解析。
Map<String, List<String>> filterSelectionsFromKey(String selectionsKey) {
  final Map<String, List<String>> selections = <String, List<String>>{};
  for (final String pair in selectionsKey.split(';')) {
    if (pair.isEmpty) {
      continue;
    }
    final int split = pair.indexOf('=');
    if (split <= 0) {
      continue;
    }
    selections[pair.substring(0, split)] = pair.substring(split + 1).split(',');
  }
  return selections;
}

/// 分类筛选结果（ selections 的 key 按字典序拼接作为缓存键 ）：只含第一页，
/// 下一页由 CategoryScreen 持 cursor 追加加载。
final filterResultProvider = FutureProvider.family<DramaPage, String>(
  (Ref ref, String selectionsKey) {
    return ref
        .watch(catalogRepositoryProvider)
        .filter(selections: filterSelectionsFromKey(selectionsKey));
  },
  retry: _noAutoRetry,
);

/// 分集失败时的重试：只给两次机会就交回调用方。
///
/// 详情页没有单独的分集错误位，失败只会表现为「刚要播放」；而播放前会
/// 等这个 provider 落地（见 `DramaDetailScreen` 的播放入口），默认的
/// 长退避重试会让按钮一直停在「正在准备播放…」。两次足够应付抖动，
/// 真失败则尽快把错误交给用户手动重试。
Duration? _shortEpisodeRetry(int retryCount, Object error) =>
    retryCount < 2 ? const Duration(milliseconds: 600) : null;

/// 某部短剧的分集列表（mock id 由 mock 仓库处理，真实 id 走 SDK）。
final episodesProvider =
    FutureProvider.family<List<EpisodeInfo>, String>((Ref ref, String seriesId) {
  return ref.watch(playbackRepositoryProvider).episodes(seriesId);
}, retry: _shortEpisodeRetry);

/// 详情页聚合（完整数据 + 多季 + 相关推荐）。
final seriesDetailProvider =
    FutureProvider.family<SeriesDetailData, String>((Ref ref, String seriesId) {
  // 详情页进出频繁，保留状态避免每次重建都闪一次骨架屏；
  // 网络数据本身在仓库层还有 10 分钟 TTL 缓存。保留同样时长后自动释放。
  final link = ref.keepAlive();
  final Timer timer = Timer(const Duration(minutes: 10), link.close);
  ref.onDispose(timer.cancel);
  return ref.watch(catalogRepositoryProvider).seriesDetail(seriesId);
});

/// 上新日历（date 为 YYYYMMDD，空取今日）。
///
/// Sama seperti feed beranda: halaman tanggal yang sama di-cache disk
/// (baris「Pembaruan Terbaru」langsung tampil saat buka app), pembaruan
/// data berjalan di belakang; gagal jaringan memakai cache sebelum gagal.
final newReleasesProvider = FutureProvider.family<List<Drama>, String>(
  (Ref ref, String date) async {
    final CatalogRepository repo = ref.watch(catalogRepositoryProvider);
    const String cacheKey = 'releases'; // tanggal hari ini selalu "terbaru"
    try {
      final List<Drama> items =
          await repo.newReleases(date: date.isEmpty ? null : date);
      if (items.isNotEmpty && date.isEmpty) {
        unawaited(FeedCache.instance.write(
          cacheKey,
          items: items,
          cursor: '',
          hasMore: false,
        ));
      }
      return items;
    } catch (_) {
      if (date.isEmpty) {
        final FeedEntry? cached = await FeedCache.instance.read(cacheKey);
        if (cached != null) {
          return cached.items;
        }
      }
      rethrow;
    }
  },
);

/// 首页推荐流的缓存键：频道 + 分页游标。
///
/// 「换一换」改变游标即可让 [homeFeedProvider] 重新取下一页；family 需要
/// 值相等语义，因此用不可变类而不是拼接字符串。
@immutable
class HomeFeedKey {
  const HomeFeedKey(this.channelLabel, [this.cursor = '']);

  final String channelLabel;

  /// 空串表示第一页。
  final String cursor;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is HomeFeedKey &&
          other.channelLabel == channelLabel &&
          other.cursor == cursor;

  @override
  int get hashCode => Object.hash(channelLabel, cursor);

  @override
  String toString() => 'HomeFeedKey($channelLabel, "$cursor")';
}

/// 首页频道数据；SDK 失败或频道未接入时降级 mock 并标记。
@immutable
class HomeFeed {
  const HomeFeed({
    required this.items,
    this.cursor = '',
    this.hasMore = false,
    this.isFallback = false,
    this.fallbackReason = '',
  });

  final List<Drama> items;

  /// 下一页游标；空串表示没有下一页（真实数据或降级数据都一样）。
  final String cursor;
  final bool hasMore;
  final bool isFallback;
  final String fallbackReason;
}

/// Cache key feed per channel (halaman pertama saja).
String _homeFeedCacheKey(String channelLabel) => 'feed:$channelLabel';

final homeFeedProvider = FutureProvider.family<HomeFeed, HomeFeedKey>(
  (Ref ref, HomeFeedKey key) async {
    final CatalogRepository repo = ref.watch(catalogRepositoryProvider);
    if (repo is MockCatalogRepository) {
      return _toFeed(
        await repo.discoverFeed(key.channelLabel, cursor: key.cursor),
      );
    }
    // Halaman pertama: kalau ada cache disk, langsung tampilkan (buka app
    // tidak lagi menunggu skeleton abu-abu), data terbaru diambil diam-diam
    // di belakang dan disimpan untuk buka berikutnya.
    final bool firstPage = key.cursor.isEmpty;
    if (firstPage) {
      final FeedEntry? cached = await FeedCache.instance
          .read(_homeFeedCacheKey(key.channelLabel));
      if (cached != null) {
        _refreshHomeFeedCacheInBackground(repo, key.channelLabel);
        return HomeFeed(
          items: cached.items,
          cursor: cached.cursor,
          hasMore: cached.hasMore,
        );
      }
    }
    try {
      final DramaPage page = await repo.discoverFeed(
        key.channelLabel,
        cursor: key.cursor,
      );
      if (page.items.isNotEmpty) {
        if (firstPage) {
          unawaited(FeedCache.instance.write(
            _homeFeedCacheKey(key.channelLabel),
            items: page.items,
            cursor: page.cursor,
            hasMore: page.hasMore,
          ));
        }
        return _toFeed(page);
      }
      // 服务端应答正常但列表为空也可能与门禁有关，一并留痕。
      // Ada cache? Tampilkan dulu, jangan langsung jatuh ke demo data.
      if (firstPage) {
        final FeedEntry? cached = await FeedCache.instance
            .read(_homeFeedCacheKey(key.channelLabel));
        if (cached != null) {
          return HomeFeed(
            items: cached.items,
            cursor: cached.cursor,
            hasMore: cached.hasMore,
          );
        }
      }
      return await _fallback(
        key.channelLabel,
        'Channel ini belum punya konten',
        kind: NetErrorKind.empty,
      );
    } on ApiException catch (error) {
      if (firstPage) {
        final FeedEntry? cached = await FeedCache.instance
            .read(_homeFeedCacheKey(key.channelLabel));
        if (cached != null) {
          return HomeFeed(
            items: cached.items,
            cursor: cached.cursor,
            hasMore: cached.hasMore,
          );
        }
      }
      return await _fallback(
        key.channelLabel,
        error.userMessage,
        kind: netErrorKindFromApiCode(error.code),
      );
    } on UnsupportedError {
      // 频道未接入是配置问题而非网络错误，不进日志。
      return await _fallback(key.channelLabel, 'Channel ini belum tersambung ke data nyata');
    }
  },
);

/// Ambil ulang feed halaman pertama di belakang dan simpan ke cache disk.
/// Tidak menyentuh provider (UI tidak berkedip); hasilnya terlihat saat
/// app dibuka berikutnya. Gagal diabaikan: cache lama tetap dipakai.
Future<void> _refreshHomeFeedCacheInBackground(
  CatalogRepository repo,
  String channelLabel,
) async {
  try {
    final DramaPage page = await repo.discoverFeed(channelLabel);
    if (page.items.isNotEmpty) {
      await FeedCache.instance.write(
        _homeFeedCacheKey(channelLabel),
        items: page.items,
        cursor: page.cursor,
        hasMore: page.hasMore,
      );
    }
  } catch (_) {
    // Jaringan gagal: cache lama tetap valid.
  }
}

HomeFeed _toFeed(DramaPage page) => HomeFeed(
  items: page.items,
  cursor: page.cursor,
  hasMore: page.hasMore,
);

/// 降级到演示数据。只给第一页且标记无下一页：游标属于真实数据源，
/// 拿它去请求演示数据没有意义；此时「换一换」退回本地轮转。
/// kind 非空时同步记进诊断日志（issue #89：此前 feed 失败完全无痕）。
Future<HomeFeed> _fallback(
  String channelLabel,
  String reason, {
  NetErrorKind? kind,
}) async {
  if (kind != null) {
    recordFeedFallback(kind: kind);
  }
  final DramaPage page = await MockCatalogRepository().discoverFeed(
    channelLabel,
  );
  return HomeFeed(
    items: page.items,
    isFallback: true,
    fallbackReason: reason,
  );
}
