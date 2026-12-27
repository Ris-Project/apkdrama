import 'package:flutter/material.dart';

import '../models/catalog.dart';
import '../models/drama.dart';
import '../theme/app_colors.dart';
import 'auto_translate_text.dart';
import 'poster_artwork.dart';
import 'rank_tile_parts.dart';

/// Baris papan drama pendek: peringkat + sampul + judul/popularitas/tag, klik masuk detail drama.
class DramaRankTile extends StatelessWidget {
  const DramaRankTile({
    super.key,
    required this.entry,
    required this.drama,
    this.onTap,
  });

  final RankEntry entry;
  final Drama drama;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final AppColors colors = context.colors;
    final String meta = drama.metaLabel;
    return Semantics(
      button: onTap != null,
      label: [
        'Peringkat ${entry.rank}',
        drama.title,
        if (entry.score.isNotEmpty) entry.score,
      ].join(', '),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 9),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: <Widget>[
              RankNumber(rank: entry.rank),
              const SizedBox(width: 10),
              Container(
                width: 62,
                height: 84,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: colors.hairline.withValues(alpha: 0.7),
                    width: 0.8,
                  ),
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: PosterArtwork(
                    drama: drama,
                    variant: PosterVariant.thumb,
                  ),
                ),
              ),
              const SizedBox(width: 13),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    AutoTranslateText(
                      drama.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 15,
                        height: 1.3,
                        fontWeight: FontWeight.w600,
                        color: colors.textPrimary,
                      ),
                    ),
                    if (entry.score.isNotEmpty) ...<Widget>[
                      const SizedBox(height: 6),
                      RankScoreLine(score: entry.score),
                    ],
                    if (entry.actor.isNotEmpty) ...<Widget>[
                      const SizedBox(height: 5),
                      AutoTranslateText(
                        entry.actor,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 10.5,
                          height: 1.2,
                          color: colors.textSecondary,
                        ),
                      ),
                    ],
                    if (meta.isNotEmpty) ...<Widget>[
                      const SizedBox(height: 5),
                      AutoTranslateText(
                        meta,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 10.5,
                          height: 1.2,
                          color: colors.textTertiary,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Icon(
                Icons.play_circle_outline_rounded,
                size: 24,
                color: colors.textTertiary,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Baris papan aktor: avatar bulat + nama/popularitas/jumlah karya/intro.
///
/// Baris aktor tidak punya halaman nyata yang bisa dibuka, karena itu sengaja tidak dibuat kontrol yang bisa diklik.
class ActorRankTile extends StatelessWidget {
  const ActorRankTile({super.key, required this.entry});

  final RankEntry entry;

  @override
  Widget build(BuildContext context) {
    final AppColors colors = context.colors;
    // Tampilkan details dari server apa adanya, jangan tambahkan semantik seperti "Karya Utama".
    final List<String> details = entry.details
        .map((String line) => line.trim())
        .where((String line) => line.isNotEmpty)
        .toList(growable: false);

    return Semantics(
      label: [
        'Peringkat ${entry.rank}',
        if (entry.actor.isNotEmpty) entry.actor,
        if (entry.score.isNotEmpty) entry.score,
        ...details,
        if (entry.intro.isNotEmpty) entry.intro,
      ].join(', '),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: <Widget>[
            RankNumber(rank: entry.rank),
            const SizedBox(width: 10),
            RankActorAvatar(url: entry.avatarUrl),
            const SizedBox(width: 13),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  if (entry.actor.isNotEmpty)
                    AutoTranslateText(
                      entry.actor,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 15,
                        height: 1.3,
                        fontWeight: FontWeight.w600,
                        color: colors.textPrimary,
                      ),
                    ),
                  if (entry.score.isNotEmpty) ...<Widget>[
                    const SizedBox(height: 5),
                    RankScoreLine(score: entry.score),
                  ],
                  if (details.isNotEmpty) ...<Widget>[
                    const SizedBox(height: 5),
                    AutoTranslateText(
                      details.join(' · '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 10.5,
                        height: 1.2,
                        color: colors.textTertiary,
                      ),
                    ),
                  ],
                  if (entry.intro.isNotEmpty) ...<Widget>[
                    const SizedBox(height: 5),
                    Text(
                      entry.intro,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11,
                        height: 1.35,
                        color: colors.textSecondary,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
