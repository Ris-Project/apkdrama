import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../models/drama.dart';
import '../theme/app_colors.dart';
import '../utils/zh_ui.dart';
import 'app_pill_button.dart';
import 'poster_artwork.dart';

/// Satu halaman feed nonton drama: video (belum siap fallback sampul) + info episode di bawah + tonton semua.
class WatchFeedPage extends StatelessWidget {
  const WatchFeedPage({
    super.key,
    required this.drama,
    required this.episodeCount,
    required this.player,
    required this.controller,
    required this.ready,
    required this.isLast,
    required this.onTogglePlay,
    required this.onOpenFull,
    this.actionFocusNode,
  });

  final Drama drama;

  /// Drama.episodes di feed asli sering 0, gunakan jumlah episode dari parsing untuk ditampilkan.
  final int episodeCount;
  final Player? player;
  final VideoController? controller;

  /// Lanjutkan menutupi sampul hingga frame pertama selesai, menghindari layar hitam pemutar.
  final bool ready;
  final bool isLast;
  final VoidCallback onTogglePlay;
  final VoidCallback onOpenFull;

  /// node fokus untuk tombol "Tonton semua episode". Setelah halaman berubah, fokus dikembalikan ke halaman ini oleh luar,
  /// Memastikan tombol 'OK' pada remote mengarah ke drama yang sedang ditonton.
  final FocusNode? actionFocusNode;

  /// tags di feed asli biasanya hanya nama kanal (seperti 'Rekomendasi'), filter untuk menghindari duplikasi.
  String get _tags => drama.tags
      .where(
        (String tag) =>
            tag.isNotEmpty && tag != '推荐' && tag != drama.category,
      )
      .map(zhUi)
      .join(' · ');

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: <Widget>[
        Positioned.fill(
          child: controller == null
              ? PosterArtwork(drama: drama, variant: PosterVariant.full)
              : const ColoredBox(color: AppTokens.playerBackground),
        ),
        if (controller != null)
          Positioned.fill(
            child: IgnorePointer(
              child: Center(
                child: Video(
                  controller: controller!,
                  controls: NoVideoControls,
                  fit: BoxFit.contain,
                ),
              ),
            ),
          ),
        // Saat frame pertama belum siap, cover di atas layer paling atas, layar hitam video tertutup.
        if (controller != null && !ready)
          Positioned.fill(
            child: IgnorePointer(
              child: PosterArtwork(
                drama: drama,
                variant: PosterVariant.full,
              ),
            ),
          ),
        Positioned.fill(
          child: IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: <Color>[
                    Colors.black.withValues(alpha: 0.34),
                    Colors.black.withValues(alpha: 0.02),
                    Colors.black.withValues(alpha: 0.90),
                  ],
                  stops: const <double>[0, 0.42, 1],
                ),
              ),
            ),
          ),
        ),
        // Klik layar untuk putar/jeda; CTA di bagian bawah lebih atas, akan menerima klik dulu.
        Positioned.fill(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onTogglePlay,
          ),
        ),
        if (player != null && ready)
          StreamBuilder<bool>(
            stream: player!.stream.playing,
            initialData: player!.state.playing,
            builder: (BuildContext context, AsyncSnapshot<bool> snapshot) {
              if (snapshot.data ?? true) {
                return const SizedBox.shrink();
              }
              return const IgnorePointer(
                child: Center(
                  child: Icon(
                    Icons.play_arrow_rounded,
                    size: 64,
                    color: Color(0x9EFFFFFF),
                    shadows: <Shadow>[
                      Shadow(color: Color(0x59000000), blurRadius: 10),
                    ],
                  ),
                ),
              );
            },
          ),
        Align(
          alignment: Alignment.bottomCenter,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 22),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  drama.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 24,
                    height: 1.2,
                    fontWeight: FontWeight.w800,
                    color: Colors.white,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  episodeCount > 0
                      ? 'Total $episodeCount episode · ${zhUi(drama.category)}'
                      : zhUi(drama.category),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    height: 1.3,
                    color: Colors.white.withValues(alpha: 0.72),
                  ),
                ),
                if (_tags.isNotEmpty) ...<Widget>[
                  const SizedBox(height: 5),
                  Text(
                    _tags,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11.5,
                      height: 1.3,
                      color: Colors.white.withValues(alpha: 0.52),
                    ),
                  ),
                ],
                const SizedBox(height: 10),
                Text(
                  drama.description,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12.5,
                    height: 1.6,
                    color: Colors.white.withValues(alpha: 0.72),
                  ),
                ),
                const SizedBox(height: 16),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                    AppPillButton(
                      label: 'Lihat Semua Episode',
                      focusNode: actionFocusNode,
                      icon: Icons.play_arrow_rounded,
                      height: 46,
                      radius: 14,
                      fontSize: 14.5,
                      fontWeight: FontWeight.w700,
                      horizontalPadding: 22,
                      onPressed: onOpenFull,
                    ),
                    const SizedBox(width: 14),
                    if (!isLast)
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          Icon(
                            Icons.keyboard_arrow_up_rounded,
                            size: 16,
                            color: Colors.white.withValues(alpha: 0.50),
                          ),
                          const SizedBox(width: 3),
                          Text(
                            'Geser atas untuk drama berikutnya',
                            style: TextStyle(
                              fontSize: 11,
                              height: 1.2,
                              color: Colors.white.withValues(alpha: 0.50),
                            ),
                          ),
                        ],
                      ),
                  ],
                ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
