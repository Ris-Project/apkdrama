import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../data/remote/openhongguo_service.dart';
import '../data/repository/repositories.dart';
import '../models/catalog.dart';
import '../models/drama.dart';
import '../models/playback.dart';
import '../player/video_output.dart';
import '../providers/data_providers.dart';
import '../theme/app_colors.dart';
import '../widgets/page_header.dart';
import '../widgets/page_layout.dart';

/// Halaman POC rantai SDK: discovery/pencarian → episode → resolve pemutar → coba putar media_kit.
/// Untuk debugging developer, UI sederhana, digerakkan log.
class SdkDebugScreen extends ConsumerStatefulWidget {
  const SdkDebugScreen({super.key});

  @override
  ConsumerState<SdkDebugScreen> createState() => _SdkDebugScreenState();
}

class _SdkDebugScreenState extends ConsumerState<SdkDebugScreen> {
  final TextEditingController _queryController = TextEditingController();

  Player? _player;
  VideoController? _videoController;

  List<Drama> _series = <Drama>[];
  Drama? _selectedSeries;
  List<EpisodeInfo> _episodes = <EpisodeInfo>[];
  EpisodeInfo? _selectedEpisode;
  PlaybackBundle? _bundle;
  StreamInfo? _selectedStream;
  bool _busy = false;
  final List<String> _logs = <String>[];

  @override
  void dispose() {
    _queryController.dispose();
    _unmountPlayer();
    super.dispose();
  }

  void _log(String line) {
    debugPrint('[sdk-poc] $line');
    setState(() {
      _logs.insert(0, line);
      if (_logs.length > 120) {
        _logs.removeLast();
      }
    });
  }

  Future<void> _run(String label, Future<void> Function() action) async {
    if (_busy) {
      return;
    }
    setState(() => _busy = true);
    _log('$label …');
    final Stopwatch watch = Stopwatch()..start();
    try {
      await action();
      _log('$label ✓ ${watch.elapsedMilliseconds}ms');
    } on ApiException catch (error) {
      final int wait = error.retryAfterMs ?? 0;
      _log('$label ✗ [${error.code}] ${error.message}'
          '${wait > 0 ? ' (disarankan tunggu ${wait}ms)' : ''}');
    } catch (error) {
      _log('$label ✗ $error');
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  // ---------- Aksi data (Tidak ada pembungkus saling eksklusif internal, digunakan ulang oleh tombol langkah demi langkah dan seluruh rute) ----------

  Future<void> _doDiscover({String channel = 'Rekomendasi'}) async {
    final DramaPage page = await ref
        .read(catalogRepositoryProvider)
        .discoverFeed(channel);
    final List<Drama> items = page.items;
    _series = items;
    _selectedSeries = items.isNotEmpty ? items.first : null;
    _selectedEpisode = null;
    _bundle = null;
    _selectedStream = null;
    _log('Total ${items.length} judul, terpilih"${_selectedSeries?.title}"');
  }

  Future<void> _doSearch(String query) async {
    final SearchPage page =
        await ref.read(catalogRepositoryProvider).searchPage(query);
    final List<Drama> items = page.items;
    _series = items;
    _selectedSeries = items.isNotEmpty ? items.first : null;
    _selectedEpisode = null;
    _bundle = null;
    _selectedStream = null;
    _log('Total ${items.length} judul, terpilih"${_selectedSeries?.title}"');
  }

  Future<void> _doEpisodes() async {
    final Drama? series = _selectedSeries;
    if (series == null) {
      throw StateError('Pilih satu drama dulu');
    }
    _episodes = await ref.read(playbackRepositoryProvider).episodes(series.id);
    _selectedEpisode = _episodes.isNotEmpty ? _episodes.first : null;
    _log('"${series.title}"total ${_episodes.length} episode, memilih episode ${_selectedEpisode?.number}');
  }

  Future<void> _doResolve() async {
    final EpisodeInfo? episode = _selectedEpisode;
    if (episode == null) {
      throw StateError('Pilih satu episode dulu');
    }
    final PlaybackBundle bundle =
        await ref.read(playbackRepositoryProvider).resolve(episode.id);
    _bundle = bundle;
    _selectedStream = bundle.preferred;
    _log('${bundle.streams.length} stream, '
        'key=${bundle.hasKey ? '${bundle.contentKeyHex.substring(0, 8)}…' : 'tidak ada'}, '
        'Durasi ${bundle.durationSeconds}s');
    if (bundle.hasKey) {
      _log('FULL-KEY ${bundle.contentKeyHex}');
    }
    for (final StreamInfo s in bundle.streams) {
      _log(' ${s.label}');
      _log('FULL-URL ${s.url}');
    }
  }

  Future<void> _discover() => _run('discover(Rekomendasi)', () => _doDiscover());

  Future<void> _search(String query) => _run('search($query)', () => _doSearch(query));

  Future<void> _loadEpisodes() => _run('listEpisodes', _doEpisodes);

  Future<void> _resolve() => _run('resolvePlayback', _doResolve);

  /// Satu klik untuk menyelesaikan: Temukan → Episode → Parse pemutaran.
  Future<void> _runChain() => _run('Seluruh jalur', () async {
        await _doDiscover();
        await _doEpisodes();
        await _doResolve();
      });

  Future<void> _resetDevice() => _run('resetDevice', () async {
        await OpenhongguoService.instance.resetDevice();
      });

  /// Diagnostik audio: baca properti penting mpv, temukan 'ada gambar tapi tidak ada suara'.
  Future<void> _audioDiagnose() => _run('Diagnostik Audio', () async {
        final Player? player = _player;
        if (player == null) {
          throw StateError('Belum diputar');
        }
        final dynamic platform = player.platform;
        Future<String> read(String prop) async {
          try {
            final Object? value = await platform.getProperty(prop);
            return '$prop = $value';
          } catch (error) {
            return '$prop <gagal baca: $error>';
          }
        }

        for (final String prop in <String>[
          'ao-current', // Backend output audio saat ini; = null adalah penyebab utama suara dibisukan
          'aid', // ID trek audio yang dipilih saat ini
          'mute',
          'volume',
          'audio-params', // Sample rate/channel audio
          'track-list', // Daftar trek media
        ]) {
          _log(await read(prop));
        }
      });

  // ---------- Pemutaran ----------

  void _unmountPlayer() {
    _player?.dispose();
    _player = null;
    _videoController = null;
  }

  /// Mode render: di simulator, vo=gpu mpv tidak bisa membuat konteks GL,
  /// Ganti ke mediacodec_embed agar MediaCodec dapat mengoutput langsung ke Surface.
  /// Pada perangkat nyata / saat gagal, kembali ke vo=gpu; Platform non-Android (Windows dll) langsung dari
  /// dimulai dari gpu, tidak mencoba embed.
  bool _useEmbedOutput = defaultVideoOutputMode() == VideoOutputMode.embed;

  String _lastVideoError = '-';

  Future<void> _play() async {
    final StreamInfo? stream = _selectedStream;
    if (stream == null || stream.url.isEmpty) {
      _log('Tidak ada stream yang bisa diputar');
      return;
    }
    await _run('play(${stream.definition})', () async {
      final bool ok = await _startPlayback(stream, embed: _useEmbedOutput);
      if (!ok && _useEmbedOutput) {
        _log('mediacodec_embed tidak menampilkan gambar, turun ke vo=gpu dan coba lagi');
        _useEmbedOutput = false;
        await _startPlayback(stream, embed: false);
      }
    });
  }

  /// Memulai pemutaran sekali; kembalikan apakah benar-benar tampil (dekoder maju + dapatkan ukuran video).
  Future<bool> _startPlayback(StreamInfo stream, {required bool embed}) async {
    _unmountPlayer();
    final Player player = Player();
    _player = player;
    _lastVideoError = '-';

    player.stream.error.listen((String e) {
      _lastVideoError = e;
      _log('MPV-ERROR $e');
    });
    player.stream.log.listen((PlayerLog e) {
      if (e.level.contains('error') || e.level.contains('warn')) {
        _log('MPV-LOG[${e.level}] ${e.prefix}: ${e.text}');
      }
    });

    // embed: MediaCodec langsung output ke Surface, menghindari kegagalan vo=gpu(OpenGL) di emulator.
    // Fallback: Perangkat Android nyata menggunakan gpu; desktop menggunakan texture (render API dengan tekstur,
    // Desktop secara eksplisit menggunakan vo=gpu akan membuat mpv membuka jendela native terpisah (diuji di W2).
    final VideoOutputMode mode = embed
        ? VideoOutputMode.embed
        : (defaultTargetPlatform == TargetPlatform.android
            ? VideoOutputMode.gpu
            : VideoOutputMode.texture);
    _videoController = VideoController(
      player,
      configuration: videoOutputConfiguration(mode),
    );
    _log('VideoController siap(vo=${mode.name})');

    // Kunci: pastikan Video widget terpasang, Surface siap, baru buka media.
    // Kalau tidak, inisialisasi mediacodec mpv akan gagal saat permukaannya NULL.
    setState(() {});
    await WidgetsBinding.instance.endOfFrame;
    await Future<void>.delayed(const Duration(milliseconds: 400));

    // Stream terenkripsi: kunci konten diserahkan ke lapisan demuxer ffmpeg (sifatnya sama dengan CLI resmi).
    // Dekripsi terjadi di tahap demux, encoder menerima plaintext, jadi efektif untuk hard decode juga.
    final PlaybackBundle? bundle = _bundle;
    if (bundle != null && bundle.hasKey && stream.protected) {
      try {
        await (player.platform as dynamic).setProperty(
          'demuxer-lavf-o',
          'decryption_key=${bundle.contentKeyHex}',
        );
        _log('decryption_key sudah diset(lapisan demux ffmpeg)');
      } catch (error) {
        _log('Gagal set parameter dekripsi: $error');
      }
    }

    // UA resmi: UA default mpv untuk CDN video ditolak (W2 Windows diuji + POC conclusion).
    try {
      await (player.platform as dynamic)
          .setProperty('user-agent', kCdnUserAgent);
    } catch (error) {
      _log('Gagal set UA: $error');
    }

    await player.open(Media(stream.url));

    bool gotVideo = false;
    for (int i = 0; i < 4; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 800));
      if (!mounted) {
        break;
      }
      final Duration pos = player.state.position;
      final int? w = player.state.width;
      final int? h = player.state.height;
      _log(
        'STATE t+${(i + 1) * 800}ms pos=${pos.inMilliseconds}ms '
        'size=${w}x$h err=$_lastVideoError',
      );
      if (pos.inMilliseconds > 0 && w != null && h != null && w > 0) {
        gotVideo = true;
        break;
      }
    }
    return gotVideo;
  }

  // ---------- UI ----------

  @override
  Widget build(BuildContext context) {
    final AppColors colors = context.colors;
    final double horizontal = horizontalPagePadding(context);
    final DataMode mode = ref.watch(dataModeProvider);

    return Scaffold(
      backgroundColor: colors.page,
      body: Column(
        children: <Widget>[
          const PageHeader(title: 'Debug SDK'),
          Expanded(
            child: ListView(
              padding: EdgeInsets.fromLTRB(horizontal, 8, horizontal, 28),
              children: <Widget>[
                _Section(
                  title: 'Sumber Data',
                  child: Row(
                    children: <Widget>[
                      _ModeChip(
                        label: 'SDK Langsung',
                        selected: mode == DataMode.sdk,
                        onTap: () => ref
                            .read(dataModeProvider.notifier)
                            .set(DataMode.sdk),
                      ),
                      const SizedBox(width: 8),
                      _ModeChip(
                        label: 'Data Demo',
                        selected: mode == DataMode.mock,
                        onTap: () => ref
                            .read(dataModeProvider.notifier)
                            .set(DataMode.mock),
                      ),
                    ],
                  ),
                ),
                _Section(
                  title: '① Discover / Cari',
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Row(
                        children: <Widget>[
                          Expanded(
                            child: TextField(
                              controller: _queryController,
                              decoration: const InputDecoration(
                                isDense: true,
                                hintText: 'Kata kunci, mis.: flash marriage',
                              ),
                              onSubmitted: _search,
                            ),
                          ),
                          const SizedBox(width: 8),
                          _ActionButton(label: 'Cari', onTap: _busy ? null : () => _search(_queryController.text)),
                          const SizedBox(width: 8),
                          _ActionButton(label: 'Discover', onTap: _busy ? null : _discover),
                        ],
                      ),
                      const SizedBox(height: 9),
                      _ActionButton(label: 'Jalankan satu ketuk(discover→episode→resolusi)', onTap: _busy ? null : _runChain),
                    ],
                  ),
                ),
                if (_series.isNotEmpty)
                  _Section(
                    title: '② Pilih drama(${_series.length})',
                    child: Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: <Widget>[
                        for (final Drama drama in _series.take(12))
                          _PickChip(
                            label: drama.title,
                            selected: identical(drama, _selectedSeries),
                            onTap: () => setState(() {
                              _selectedSeries = drama;
                              _selectedEpisode = null;
                              _bundle = null;
                              _selectedStream = null;
                            }),
                          ),
                      ],
                    ),
                  ),
                if (_selectedSeries != null)
                  _Section(
                    title: '③ Episode(${_episodes.length})',
                    child: Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: <Widget>[
                        _ActionButton(
                          label: 'Muat Episode',
                          onTap: _busy ? null : _loadEpisodes,
                        ),
                        for (final EpisodeInfo episode in _episodes.take(20))
                          _PickChip(
                            label: '${episode.number}',
                            selected: identical(episode, _selectedEpisode),
                            onTap: () => setState(() {
                              _selectedEpisode = episode;
                              _bundle = null;
                              _selectedStream = null;
                            }),
                          ),
                      ],
                    ),
                  ),
                if (_selectedEpisode != null)
                  _Section(
                    title: '④ Resolusi pemutaran',
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        _ActionButton(label: 'Resolusi & Putar', onTap: _busy ? null : _resolve),
                        if (_bundle != null) ...<Widget>[
                          const SizedBox(height: 8),
                          Text(
                            'Kunci: ${_bundle!.hasKey ? _bundle!.contentKeyHex : 'Tidak ada（tanpa enkripsi / resolusi gagal）'}',
                            style: TextStyle(
                              fontSize: 11,
                              color: colors.textSecondary,
                            ),
                          ),
                          const SizedBox(height: 6),
                          for (final StreamInfo s in _bundle!.streams)
                            _PickChip(
                              label: s.label,
                              selected: identical(s, _selectedStream),
                              onTap: () =>
                                  setState(() => _selectedStream = s),
                            ),
                        ],
                      ],
                    ),
                  ),
                if (_selectedStream != null)
                  _Section(
                    title: '⑤ Uji putar(media_kit)',
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        if (_videoController != null)
                          ClipRRect(
                            borderRadius: BorderRadius.circular(10),
                            child: AspectRatio(
                              aspectRatio: 16 / 9,
                              child: Video(controller: _videoController!),
                            ),
                          ),
                        const SizedBox(height: 8),
                        Row(
                          children: <Widget>[
                            _ActionButton(
                              label: 'Putar stream terpilih',
                              onTap: _busy ? null : _play,
                            ),
                            const SizedBox(width: 8),
                            _ActionButton(
                              label: 'Hentikan',
                              onTap: _busy
                                  ? null
                                  : () {
                                      _unmountPlayer();
                                      setState(() {});
                                    },
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                _Section(
                  title: 'Perangkat / Log',
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Row(
                        children: <Widget>[
                          _ActionButton(label: 'Reset Perangkat', onTap: _busy ? null : _resetDevice),
                          const SizedBox(width: 8),
                          _ActionButton(
                            label: 'Diagnostik Audio',
                            onTap: _busy ? null : _audioDiagnose,
                          ),
                          const SizedBox(width: 8),
                          _ActionButton(
                            label: 'Kosongkan Log',
                            onTap: () => setState(() => _logs.clear()),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Container(
                        width: double.infinity,
                        constraints: const BoxConstraints(maxHeight: 220),
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: colors.surfaceMuted,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: SingleChildScrollView(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              for (final String line in _logs)
                                Text(
                                  line,
                                  style: TextStyle(
                                    fontSize: 10.5,
                                    height: 1.5,
                                    color: colors.textSecondary,
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Section extends StatelessWidget {
  const _Section({required this.title, required this.child});

  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final AppColors colors = context.colors;
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Material(
        color: colors.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(color: colors.hairline, width: 0.8),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 11, 14, 13),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                title,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: colors.textPrimary,
                ),
              ),
              const SizedBox(height: 9),
              child,
            ],
          ),
        ),
      ),
    );
  }
}

class _ActionButton extends StatelessWidget {
  const _ActionButton({required this.label, required this.onTap});

  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final AppColors colors = context.colors;
    final bool enabled = onTap != null;
    return Material(
      color: enabled ? colors.brandStrong : colors.surfaceMuted,
      borderRadius: BorderRadius.circular(8),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: enabled ? colors.onBrand : colors.textTertiary,
            ),
          ),
        ),
      ),
    );
  }
}

class _PickChip extends StatelessWidget {
  const _PickChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final AppColors colors = context.colors;
    return Material(
      color: selected ? colors.brandStrong : colors.surfaceMuted,
      borderRadius: BorderRadius.circular(7),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(7),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
              color: selected ? colors.onBrand : colors.textSecondary,
            ),
          ),
        ),
      ),
    );
  }
}

class _ModeChip extends StatelessWidget {
  const _ModeChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final AppColors colors = context.colors;
    return Material(
      color: selected ? colors.brandStrong : Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(8),
        side: BorderSide(color: selected ? colors.brandStrong : colors.hairline),
      ),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: selected ? colors.onBrand : colors.textSecondary,
            ),
          ),
        ),
      ),
    );
  }
}
