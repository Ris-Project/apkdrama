import 'package:flutter/material.dart';

import '../models/drama.dart';
import '../theme/app_colors.dart';
import '../utils/copy_title.dart';
import '../utils/season_badge.dart';
import '../utils/zh_ui.dart';
import 'auto_translate_text.dart';
import 'poster_artwork.dart';

class DramaCard extends StatelessWidget {
  const DramaCard({
    super.key,
    required this.drama,
    required this.onTap,
    this.showBadge = true,
    this.showSeasonBadge = false,
  });

  final Drama drama;
  final VoidCallback onTap;
  final bool showBadge;

  /// Deteksi "Musim N" dari judul drama lewat regex dan tampilkan di pojok kiri atas; hanya aktif di halaman hasil pencarian,
  /// Hindari penandaan yang salah di halaman utama dan sejenisnya.
  final bool showSeasonBadge;

  @override
  Widget build(BuildContext context) {
    final AppColors colors = context.colors;
    // Data asli mungkin tidak memiliki rating (rating<=0) dan viewers (jumlah penonton) kosong, sembunyikan dalam kasus ini.
    final String metaLine = drama.rating > 0
        ? '${drama.ratingLabel} · ${zhUi(drama.category)}'
        : zhUi(drama.category);
    // Badge nomor musim hanya diaknolgi saat aktif dan benar-benar multi-musim: drama single musim tidak memiliki konsep nomor musim,
    // Jangan gunakan regex, hindari mengenali 'musim 3' sebagai nomor musim. Penentian multi-musim utamanya menggunakan
    // Nomor musim yang tepat; nomor musim juga bisa dikenali hanya jika ada tanda detail (isMultiSeason) -
    // "Rekomendasi Pencarian" item tidak mengkonsumsi kuota untuk mendeteksi jumlah musim, menggunakan fallback berdasarkan penanda. Setelah terdeteksi,
    // Alternatif badge server, hindari dua label di pojok kiri yang berhimpitan.
    final bool multiSeason = drama.seasonCount > 1;
    final bool seasonMarked =
        multiSeason || drama.isMultiSeason;
    final String? seasonBadge =
        showSeasonBadge && seasonMarked ? seasonBadgeFromTitle(drama.title) : null;
    final String? topLeftBadge = seasonBadge ?? drama.badge;
    // Di pojok kiri bawah, jumlah total musim harus didapatkan untuk menggabungkannya menjadi 'Total X musim N episode'; hanya ada tanda musim ganda,
    // Jika jumlah musim tidak diketahui, pertahankan "Semua N episode", jangan tampilkan jumlah musim yang ambigu.
    final String episodeBadge = multiSeason
        ? '${drama.seasonCount} musim · ${drama.episodes} episode'
        : 'Total ${drama.episodes} episode';
    return Semantics(
      button: true,
      label: '${drama.title}, ${drama.metaLabel}'
          '${drama.seasonCount > 1 ? ', total ${drama.seasonCount} musim' : ''}'
          '${drama.rating > 0 ? ', penilaian ${drama.ratingLabel}' : ''}',
      child: InkWell(
        onTap: onTap,
        // Tekan lama kartu = salin judul drama ke clipboard.
        onLongPress: () => copyTitle(drama.title),
        borderRadius: BorderRadius.circular(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Expanded(
              child: Container(
                width: double.infinity,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: colors.hairline.withValues(alpha: 0.7),
                    width: 0.8,
                  ),
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(14),
                  child: Stack(
                    fit: StackFit.expand,
                    children: <Widget>[
                      PosterArtwork(drama: drama),
                      if (showBadge && topLeftBadge != null)
                        Positioned(
                          top: 7,
                          left: 7,
                          child: _Tag(
                            label: topLeftBadge,
                            background: colors.brandStrong,
                            foreground: colors.onBrand,
                          ),
                        ),
                      // Saat episodeCount hilang (0) sembunyikan badge, hindari '0 episode'.
                      if (showBadge && drama.episodes > 0)
                        Positioned(
                          left: 7,
                          bottom: 7,
                          child: _Tag(
                            label: episodeBadge,
                            background: Colors.black.withValues(alpha: 0.52),
                            foreground: Colors.white.withValues(alpha: 0.92),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(height: 7),
            AutoTranslateText(
              drama.title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 13.5,
                height: 1.32,
                fontWeight: FontWeight.w600,
                color: colors.textPrimary,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              metaLine,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11,
                height: 1.25,
                color: colors.textTertiary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Tag extends StatelessWidget {
  const _Tag({
    required this.label,
    required this.background,
    required this.foreground,
  });

  final String label;
  final Color background;
  final Color foreground;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2.5),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(5),
      ),
      // Badge server bisa berbahasa China: lewat AutoTranslateText, teks
      // China disembunyikan sampai versi Indonesia-nya siap.
      child: AutoTranslateText(
        label,
        style: TextStyle(
          fontSize: 9,
          height: 1.1,
          fontWeight: FontWeight.w500,
          letterSpacing: 0.2,
          color: foreground,
        ),
      ),
    );
  }
}
