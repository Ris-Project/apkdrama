import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../download/download_paths.dart';
import '../models/drama.dart';
import '../providers/download_providers.dart';
import '../screens/player_screen.dart';
import '../services/download/download_store.dart';
import '../services/gallery_export.dart';
import '../theme/app_colors.dart';
import '../widgets/empty_state.dart';
import '../widgets/page_header.dart';
import '../widgets/page_layout.dart';
import '../widgets/underline_tabs.dart';
import '../widgets/ambient_glow.dart';

/// Unduhan Saya: drama yang sudah diunduh dikelompokkan per drama; yang sedang mengunduh menampilkan antrean dan progres.
class DownloadsScreen extends ConsumerStatefulWidget {
  const DownloadsScreen({super.key, required this.onBrowse});

  final VoidCallback onBrowse;

  @override
  ConsumerState<DownloadsScreen> createState() => _DownloadsScreenState();
}

class _DownloadsScreenState extends ConsumerState<DownloadsScreen> {
  int _tabIndex = 0;
  bool _gallerySyncStarted = false;

  void _goBrowse() {
    widget.onBrowse();
    Navigator.of(context).maybePop();
  }

  @override
  void initState() {
    super.initState();
    // Migrasi galeri sekali per sesi: ekspor episode yang terunduh SEBELUM
    // fitur galeri ada (tanpa penanda .gallery). Hasil menyegarkan daftar;
    // jumlah yang baru diekspor diberi tahu lewat snackbar global.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_gallerySyncStarted) {
        return;
      }
      _gallerySyncStarted = true;
      unawaited(
        GalleryExporter.syncDownloadsToGallery().then((int exported) {
          if (exported > 0 && mounted) {
            ref.invalidate(downloadStoreProvider);
            GalleryExporter.notifyGallerySaved(
              '$exported episode tersimpan ke galeri HP (Movies/ApexDrama)',
            );
          }
        }),
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final AppColors colors = context.colors;
    final double horizontal = horizontalPagePadding(context);
    final AsyncValue<DownloadSnapshot> snapshot =
        ref.watch(downloadStoreProvider);
    final ValueNotifier<List<DownloadQueueItem>> queue =
        ref.watch(downloadManagerProvider).queue;

    return Scaffold(
      backgroundColor: colors.page,
      body: AmbientGlow(
        child: Column(
          children: <Widget>[
            const PageHeader(title: 'Unduhan Saya'),
            Padding(
              padding: EdgeInsets.symmetric(horizontal: horizontal),
              child: UnderlineTabs(
                labels: const <String>['Terunduh', 'Mengunduh'],
                selectedIndex: _tabIndex,
                onChanged: (int index) => setState(() => _tabIndex = index),
              ),
            ),
            Expanded(
              child: SafeArea(
                top: false,
                child: _tabIndex == 0
                    ? _DownloadedList(snapshot: snapshot, onBrowse: _goBrowse)
                    : _QueueList(
                        queue: queue,
                        manager: ref.read(downloadManagerProvider),
                        onBrowse: _goBrowse,
                      ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DownloadedList extends ConsumerWidget {
  const _DownloadedList({required this.snapshot, required this.onBrowse});

  final AsyncValue<DownloadSnapshot> snapshot;
  final VoidCallback onBrowse;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return snapshot.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (Object error, StackTrace _) => Center(
        child: Text('Gagal membaca daftar unduhan: $error',
            style: const TextStyle(fontSize: 13)),
      ),
      data: (DownloadSnapshot data) {
        if (data.dramas.isEmpty) {
          return Center(
            child: SingleChildScrollView(
              child: EmptyState(
                icon: Icons.file_download_outlined,
                accent: const Color(0xFF7E9BE0),
                title: 'Belum ada unduhan',
                message: 'Di halaman detail, tekan lama nomor episode untuk mengunduh seluruh episode dan menonton offline',
                actionLabel: 'Jelajahi',
                onAction: onBrowse,
              ),
            ),
          );
        }
        return ListView.builder(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          itemCount: data.dramas.length,
          itemBuilder: (BuildContext context, int index) {
            final DownloadedDrama drama = data.dramas[index];
            return _DramaCard(drama: drama);
          },
        );
      },
    );
  }
}

class _DramaCard extends ConsumerStatefulWidget {
  const _DramaCard({required this.drama});

  final DownloadedDrama drama;

  @override
  ConsumerState<_DramaCard> createState() => _DramaCardState();
}

class _DramaCardState extends ConsumerState<_DramaCard> {
  bool _expanded = false;
  bool _deleting = false;

  DownloadedDrama get drama => widget.drama;

  Future<void> _deleteEpisode(String episodeId) async {
    if (_deleting) {
      return;
    }
    setState(() => _deleting = true);
    String? error;
    try {
      for (final String root in await DownloadPaths.knownRoots()) {
        await DownloadStore.deleteEpisode(root, drama.id, episodeId);
      }
    } catch (e) {
      // On Windows file in use (being played/anti-virus scan) will throw: show prompt instead of silent.
      error = '$e';
    }
    if (mounted) {
      setState(() => _deleting = false);
    }
    if (error != null) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Gagal menghapus: $error')),
        );
      }
      return;
    }
    ref.invalidate(downloadStoreProvider);
  }

  void _play(DownloadedEpisode episode) {
    unawaited(openPlayer(
      context,
      _minimalDrama(),
      episodeNumber: episode.number <= 0 ? 1 : episode.number,
      localEpisodeId: episode.episodeId,
    ));
  }

  /// Hanya ada id drama / judul drama / warna cover di lokal, buat Drama minimal untuk halaman pemutaran;
  /// Pemutaran offline menggunakan cabang localEpisodeId, tidak bergantung pada informasi jumlah episode di sini.
  Drama _minimalDrama() => Drama(
        id: drama.id,
        title: drama.title,
        kind: '',
        category: '',
        tags: const <String>[],
        episodes: drama.episodes.length,
        rating: 0,
        viewers: '',
        description: '',
        coverColors: <Color>[
          for (final int value in drama.coverSeed) Color(value),
        ],
        episodeTitles: const <String>[],
      );

  @override
  Widget build(BuildContext context) {
    final AppColors colors = context.colors;
    final List<DownloadedEpisode> episodes = drama.episodes.values.toList()
      ..sort((DownloadedEpisode a, DownloadedEpisode b) =>
          a.number.compareTo(b.number));
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          InkWell(
            onTap: () => setState(() => _expanded = !_expanded),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    Expanded(
                      child: Text(
                        drama.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    AnimatedRotation(
                      turns: _expanded ? 0.5 : 0,
                      duration: const Duration(milliseconds: 180),
                      child: Icon(
                        Icons.keyboard_arrow_down_rounded,
                        size: 20,
                        color: colors.textSecondary,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  'Terunduh ${drama.episodes.length} episode · '
                  '${_totalSize(drama)}',
                  style: TextStyle(
                    fontSize: 12,
                    color: colors.textSecondary,
                  ),
                ),
              ],
            ),
          ),
          if (_expanded) ...<Widget>[
            const SizedBox(height: 8),
            for (final DownloadedEpisode episode in episodes)
              _EpisodeRow(
                episode: episode,
                deleting: _deleting,
                onPlay: () => _play(episode),
                onDelete: () => unawaited(_deleteEpisode(episode.episodeId)),
              ),
          ],
        ],
      ),
    );
  }

  static String _totalSize(DownloadedDrama drama) {
    int bytes = 0;
    for (final DownloadedEpisode episode in drama.episodes.values) {
      bytes += episode.sizeBytes;
    }
    return formatDownloadSize(bytes);
  }
}

/// Teks terbaca jumlah byte (KB / MB), dipakai bersama dua tempat di halaman unduhan.
String formatDownloadSize(int bytes) {
  if (bytes < 1 << 20) {
    return '${(bytes / (1 << 10)).toStringAsFixed(0)} KB';
  }
  return '${(bytes / (1 << 20)).toStringAsFixed(1)} MB';
}

class _EpisodeRow extends StatelessWidget {
  const _EpisodeRow({
    required this.episode,
    required this.deleting,
    required this.onPlay,
    required this.onDelete,
  });

  final DownloadedEpisode episode;
  final bool deleting;
  final VoidCallback onPlay;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final AppColors colors = context.colors;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: <Widget>[
          Expanded(
            child: Row(
              children: <Widget>[
                Flexible(
                  child: Text(
                    episode.number > 0
                        ? 'Episode ${episode.number}'
                        : 'Episode tidak dikenal',
                    style: const TextStyle(fontSize: 13.5),
                  ),
                ),
                if (episode.inGallery) ...<Widget>[
                  const SizedBox(width: 8),
                  Icon(
                    Icons.photo_library_outlined,
                    size: 14,
                    color: colors.textSecondary,
                  ),
                  const SizedBox(width: 3),
                  Text(
                    'Di galeri',
                    style: TextStyle(
                      fontSize: 11,
                      color: colors.textSecondary,
                    ),
                  ),
                ],
              ],
            ),
          ),
          Text(
            formatDownloadSize(episode.sizeBytes),
            style: TextStyle(fontSize: 11.5, color: colors.textSecondary),
          ),
          IconButton(
            tooltip: 'Putar',
            icon: const Icon(Icons.play_circle_outline_rounded, size: 22),
            onPressed: onPlay,
          ),
          IconButton(
            tooltip: 'Hapus',
            icon: _DeleteActionIcon(
              deleting: deleting,
              colors: colors,
            ),
            onPressed: deleting ? null : onDelete,
          ),
        ],
      ),
    );
  }

}

/// Ikon kecil tombol hapus: berputar saat sedang berjalan, jika tidak menggambar outline hapus.
class _DeleteActionIcon extends StatelessWidget {
  const _DeleteActionIcon({required this.deleting, required this.colors});

  final bool deleting;
  final AppColors colors;

  @override
  Widget build(BuildContext context) {
    if (deleting) {
      return SizedBox(
        width: 22,
        height: 22,
        child: const CircularProgressIndicator(strokeWidth: 2),
      );
    }
    return Icon(
      Icons.delete_outline_rounded,
      size: 22,
      color: colors.textSecondary,
    );
  }
}

class _QueueList extends ConsumerWidget {
  const _QueueList({
    required this.queue,
    required this.manager,
    required this.onBrowse,
  });

  final ValueNotifier<List<DownloadQueueItem>> queue;
  final DownloadManager manager;
  final VoidCallback onBrowse;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return ValueListenableBuilder<List<DownloadQueueItem>>(
      valueListenable: queue,
      builder:
          (BuildContext context, List<DownloadQueueItem> items, Widget? _) {
        if (items.isEmpty) {
          return Center(
            child: SingleChildScrollView(
              child: EmptyState(
                icon: Icons.downloading_rounded,
                accent: const Color(0xFF7E9BE0),
                title: 'Belum ada tugas yang sedang mengunduh',
                message: 'Setelah terunduh bisa ditonton offline, kapan saja',
                actionLabel: 'Jelajahi',
                onAction: onBrowse,
              ),
            ),
          );
        }
        return ListView.builder(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          itemCount: items.length,
          itemBuilder: (BuildContext context, int index) {
            final DownloadQueueItem item = items[index];
            return _QueueCard(item: item, manager: manager);
          },
        );
      },
    );
  }
}

class _QueueCard extends StatelessWidget {
  const _QueueCard({required this.item, required this.manager});

  final DownloadQueueItem item;
  final DownloadManager manager;

  @override
  Widget build(BuildContext context) {
    final AppColors colors = context.colors;
    final String statusLabel = switch (item.status) {
      DownloadQueueStatus.queued => 'Dalam antrean',
      DownloadQueueStatus.running => 'Mengunduh',
      DownloadQueueStatus.completed => 'Selesai',
      DownloadQueueStatus.failed => 'Gagal',
    };
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        children: <Widget>[
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  '${item.dramaTitle} · Episode ${item.episodeNumber}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 6),
                if (item.status == DownloadQueueStatus.running)
                  ValueListenableBuilder<double>(
                    valueListenable: manager.progressOf(item.episodeId),
                    builder: (BuildContext context, double value, _) => Row(
                      children: <Widget>[
                        Expanded(
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(3),
                            child: LinearProgressIndicator(
                              value: value <= 0 ? null : value,
                              minHeight: 4,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          value <= 0
                              ? statusLabel
                              : '${(value * 100).toStringAsFixed(0)}%',
                          style: TextStyle(
                            fontSize: 11.5,
                            color: colors.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  )
                else
                  Text(
                    item.error ?? statusLabel,
                    style: TextStyle(
                      fontSize: 12,
                      color: item.status == DownloadQueueStatus.failed
                          ? colors.textTertiary
                          : colors.textSecondary,
                    ),
                  ),
              ],
            ),
          ),
          if (item.status == DownloadQueueStatus.queued ||
              item.status == DownloadQueueStatus.running)
            IconButton(
              tooltip: 'Batal',
              icon: const Icon(Icons.close_rounded, size: 20),
              onPressed: () => manager.cancel(item.episodeId),
            ),
        ],
      ),
    );
  }
}
