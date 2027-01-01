import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/drama.dart';
import '../models/playback.dart';
import '../models/series_detail.dart';
import '../theme/detail_palette.dart';
import '../utils/copy_title.dart';
import '../utils/zh_ui.dart';
import 'app_pill_button.dart';
import 'auto_translate_text.dart';
import 'poster_artwork.dart';

/// Badan dua kolom desktop / halaman detail layar lebar (aktif saat lebar >= 840px).
///
/// Melayani seragam Windows / macOS / Linux dan tablet lanskap; semua data dan status oleh
/// Dimiliki `DramaDetailScreen`, komponen ini hanya bertanggung jawab atas layout layar lebar dan pergantian rentang episode.
class DramaDetailDesktopBody extends StatefulWidget {
  const DramaDetailDesktopBody({
    super.key,
    required this.drama,
    required this.isFavorite,
    required this.onToggleFavorite,
    required this.episodes,
    required this.isLoadingEpisodes,
    required this.fallbackEpisodes,
    required this.selectedEpisode,
    required this.onSelectEpisode,
    this.onDownloadEpisode,
    required this.seasons,
    required this.selectedSeasonIndex,
    required this.onSelectSeason,
    required this.onPlay,
    this.isPreparingPlayback = false,
  });

  final Drama drama;
  final bool isFavorite;
  final VoidCallback onToggleFavorite;
  final List<EpisodeInfo>? episodes;
  final bool isLoadingEpisodes;
  final int fallbackEpisodes;
  final int selectedEpisode;
  final ValueChanged<int> onSelectEpisode;

  /// Tekan lama nomor episode untuk mengunduh episode; tidak merespon jika kosong.
  final void Function(EpisodeInfo episode)? onDownloadEpisode;
  final List<SeasonInfo> seasons;
  final int selectedSeasonIndex;
  final ValueChanged<int> onSelectSeason;
  final VoidCallback onPlay;

  /// Sedang menunggu episode dimuat: tombol putar dinonaktifkan dan teks diubah.
  final bool isPreparingPlayback;

  @override
  State<DramaDetailDesktopBody> createState() => _DramaDetailDesktopBodyState();
}

class _DramaDetailDesktopBodyState extends State<DramaDetailDesktopBody> {
  static const int _pageSize = 30;

  int _rangeIndex = 0;
  bool _synopsisExpanded = false;

  int get _totalCount {
    final List<EpisodeInfo>? list = widget.episodes;
    if (list != null && list.isNotEmpty) {
      return list.length;
    }
    return widget.fallbackEpisodes;
  }

  @override
  void initState() {
    super.initState();
    _syncRangeToEpisode(widget.selectedEpisode);
  }

  @override
  void didUpdateWidget(covariant DramaDetailDesktopBody oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.selectedSeasonIndex != widget.selectedSeasonIndex ||
        oldWidget.drama.id != widget.drama.id) {
      _syncRangeToEpisode(widget.selectedEpisode);
    }
  }

  void _syncRangeToEpisode(int ep) {
    final int safe = ep < 1 ? 1 : ep;
    _rangeIndex = (safe - 1) ~/ _pageSize;
  }

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        SizedBox(
          width: 396,
          child: _LeftInfoPanel(
            drama: widget.drama,
            totalCount: _totalCount,
            selectedEpisode: widget.selectedEpisode,
            isFavorite: widget.isFavorite,
            onToggleFavorite: widget.onToggleFavorite,
            onPlay: widget.onPlay,
            isPreparingPlayback: widget.isPreparingPlayback,
            synopsisExpanded: _synopsisExpanded,
            onToggleSynopsis: () =>
                setState(() => _synopsisExpanded = !_synopsisExpanded),
          ),
        ),
        const SizedBox(width: 28),
        Expanded(
          child: _RightEpisodePanel(
            totalCount: _totalCount,
            isLoading: widget.isLoadingEpisodes,
            selectedEpisode: widget.selectedEpisode,
            rangeIndex: _rangeIndex,
            pageSize: _pageSize,
            seasons: widget.seasons,
            selectedSeasonIndex: widget.selectedSeasonIndex,
            onSelectSeason: widget.onSelectSeason,
            onSelectRange: (int idx) => setState(() => _rangeIndex = idx),
            onLocateCurrent: () =>
                setState(() => _syncRangeToEpisode(widget.selectedEpisode)),
            onSelectEpisode: widget.onSelectEpisode,
            onDownloadEpisode: widget.onDownloadEpisode,
            episodes: widget.episodes,
          ),
        ),
      ],
    );
  }
}

class _LeftInfoPanel extends StatelessWidget {
  const _LeftInfoPanel({
    required this.drama,
    required this.totalCount,
    required this.selectedEpisode,
    required this.isFavorite,
    required this.onToggleFavorite,
    required this.onPlay,
    required this.isPreparingPlayback,
    required this.synopsisExpanded,
    required this.onToggleSynopsis,
  });

  final Drama drama;
  final int totalCount;
  final int selectedEpisode;
  final bool isFavorite;
  final VoidCallback onToggleFavorite;
  final VoidCallback onPlay;
  final bool isPreparingPlayback;
  final bool synopsisExpanded;
  final VoidCallback onToggleSynopsis;

  @override
  Widget build(BuildContext context) {
    final DetailPalette palette = DetailPalette.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: SizedBox(
                width: 126,
                height: 176,
                child: PosterArtwork(
                  drama: drama,
                  variant: PosterVariant.full,
                ),
              ),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  // Ketuk judul = salin ke clipboard (global "salin judul").
                  GestureDetector(
                    onTap: () => copyTitle(drama.title),
                    child: AutoTranslateText(
                      drama.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 21,
                        height: 1.3,
                        fontWeight: FontWeight.w800,
                        color: palette.textPrimary,
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  if (drama.tags.isNotEmpty)
                    _metaLine(
                      drama.tags.map(zhUi).join(' · '),
                      highlight: true,
                      palette: palette,
                    ),
                  _metaLine(
                    '${zhUi(drama.category)} · total $totalCount episode'
                    '${drama.kind.isNotEmpty ? ' · ${zhUi(drama.kind)}' : ''}',
                    palette: palette,
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 18),
        Row(
          children: <Widget>[
            Expanded(
              child: AppPillButton(
                label: isPreparingPlayback
                    ? 'Menyiapkan pemutaran…'
                    : 'Putar · Episode $selectedEpisode',
                icon: isPreparingPlayback ? null : Icons.play_arrow_rounded,
                onPressed: totalCount > 0 && !isPreparingPlayback
                    ? onPlay
                    : null,
                height: 44,
                fontSize: 14.5,
                fontWeight: FontWeight.w700,
                expand: true,
              ),
            ),
            const SizedBox(width: 10),
            _FavoritePill(isFavorite: isFavorite, onTap: onToggleFavorite),
          ],
        ),
        if (drama.description.trim().isNotEmpty) ...<Widget>[
          const SizedBox(height: 16),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
            decoration: BoxDecoration(
              color: palette.surface,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: palette.hairline,
                width: 0.8,
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                AutoTranslateText(
                  drama.description,
                  maxLines: synopsisExpanded ? null : 4,
                  overflow: synopsisExpanded
                      ? TextOverflow.visible
                      : TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12.5,
                    height: 1.65,
                    color: palette.textSecondary,
                  ),
                ),
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton(
                    onPressed: onToggleSynopsis,
                    style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 4,
                        vertical: 2,
                      ),
                      minimumSize: Size.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      foregroundColor: palette.accentText,
                    ),
                    child: Text(
                      synopsisExpanded ? 'Tutup Sinopsis' : 'Buka Sinopsis',
                      style: const TextStyle(fontSize: 12),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }

  Widget _metaLine(
    String text, {
    required DetailPalette palette,
    bool highlight = false,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 5),
      child: Text(
        text,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: 12.5,
          height: 1.4,
          color: highlight ? palette.textPrimary : palette.textTertiary,
        ),
      ),
    );
  }
}

class _FavoritePill extends StatelessWidget {
  const _FavoritePill({required this.isFavorite, required this.onTap});

  final bool isFavorite;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final DetailPalette palette = DetailPalette.of(context);
    return Material(
      color: isFavorite ? palette.accentSoft : palette.surfaceMuted,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(999),
        side: BorderSide(
          color: isFavorite ? palette.accentSoftBorder : palette.hairline,
          width: 0.9,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: SizedBox(
          height: 44,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Icon(
                  isFavorite ? Icons.star_rounded : Icons.star_outline_rounded,
                  size: 18,
                  color: isFavorite ? palette.accentText : palette.textPrimary,
                ),
                const SizedBox(width: 6),
                Text(
                  isFavorite ? 'Diikuti' : 'Mengikuti',
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    color: isFavorite ? palette.accentText : palette.textPrimary,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _RightEpisodePanel extends StatefulWidget {
  const _RightEpisodePanel({
    required this.totalCount,
    required this.isLoading,
    required this.selectedEpisode,
    required this.rangeIndex,
    required this.pageSize,
    required this.seasons,
    required this.selectedSeasonIndex,
    required this.onSelectSeason,
    required this.onSelectRange,
    required this.onLocateCurrent,
    required this.onSelectEpisode,
    this.onDownloadEpisode,
    this.episodes,
  });

  final int totalCount;
  final bool isLoading;
  final int selectedEpisode;
  final int rangeIndex;
  final int pageSize;
  final List<SeasonInfo> seasons;
  final int selectedSeasonIndex;
  final ValueChanged<int> onSelectSeason;
  final ValueChanged<int> onSelectRange;
  final VoidCallback onLocateCurrent;
  final ValueChanged<int> onSelectEpisode;

  /// Tekan lama nomor episode untuk mengunduh episode; tidak merespon jika kosong.
  final void Function(EpisodeInfo episode)? onDownloadEpisode;
  final List<EpisodeInfo>? episodes;

  @override
  State<_RightEpisodePanel> createState() => _RightEpisodePanelState();
}

class _RightEpisodePanelState extends State<_RightEpisodePanel> {
  /// Alur vertikal remote: Musim → Rentang cepat (misalnya 31-61) → Grid episode.
  ///
  /// Ketiga blok ini berada di subtree yang berbeda, traversal murni seringkali tidak dapat menyeberanginya (terutama setelah pemotongan musim dan grid yang dirender baru),
  /// Jadi, secara eksplisit serahkan fokus.
  final FocusNode _firstRangeFocus = FocusNode(debugLabel: 'range.first');
  final FocusNode _firstGridFocus = FocusNode(debugLabel: 'episode.first');

  @override
  void dispose() {
    _firstRangeFocus.dispose();
    _firstGridFocus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final DetailPalette palette = DetailPalette.of(context);
    final int rangeCount = widget.totalCount <= 0
        ? 0
        : ((widget.totalCount - 1) ~/ widget.pageSize) + 1;
    final int safeRange = rangeCount == 0
        ? 0
        : widget.rangeIndex.clamp(0, rangeCount - 1);
    final int startEp = safeRange * widget.pageSize + 1;
    final int endEp = widget.totalCount <= 0
        ? 0
        : ((safeRange + 1) * widget.pageSize).clamp(1, widget.totalCount);

    return Container(
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 20),
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: palette.hairline,
          width: 0.8,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Text(
                'Pilih Episode',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  color: palette.textPrimary,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  widget.totalCount > 0
                      ? widget.seasons.isNotEmpty
                          ? 'Total ${widget.totalCount} episode · saat ini episode ${widget.selectedEpisode} · ketuk nama musim untuk berganti musim'
                          : 'Total ${widget.totalCount} episode · saat ini episode ${widget.selectedEpisode}'
                      : 'Belum tayang',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12.5,
                    color: palette.textSecondary,
                  ),
                ),
              ),
              const Spacer(),
              if (rangeCount > 1)
                TextButton(
                  onPressed: widget.onLocateCurrent,
                  style: TextButton.styleFrom(
                    foregroundColor: palette.accentText,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    minimumSize: Size.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  child: const Text('Ke Episode Aktif', style: TextStyle(fontSize: 12.5)),
                ),
            ],
          ),
          if (widget.seasons.isNotEmpty) ...<Widget>[
            const SizedBox(height: 12),
            _DesktopSeasonBar(
              seasons: widget.seasons,
              selectedIndex: widget.selectedSeasonIndex,
              onSelect: widget.onSelectSeason,
              // ↓ Lokasi masuk ditentukan sendiri oleh musim: saat dilipat/diperluas, masuk terlebih dahulu ke grid kartu musim,
              // Jika tidak, serahkan ke bilah rentang / grid pemilihan episode. ≤30 episode tidak ada bilah rentang → pilih episode langsung.
              downTarget:
                  rangeCount > 1 ? _firstRangeFocus : _firstGridFocus,
            ),
          ],
          if (rangeCount > 1) ...<Widget>[
            const SizedBox(height: 12),
            _DownTo(
              target: _firstGridFocus,
              child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: List<Widget>.generate(rangeCount, (int idx) {
                final int s = idx * widget.pageSize + 1;
                final int e = ((idx + 1) * widget.pageSize).clamp(1, widget.totalCount);
                final bool active = idx == safeRange;
                return InkWell(
                  onTap: () => widget.onSelectRange(idx),
                  focusNode: idx == 0 ? _firstRangeFocus : null,
                  borderRadius: BorderRadius.circular(999),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(999),
                      color: active ? palette.accentSoft : Colors.transparent,
                      border: Border.all(
                        color: active
                            ? palette.accentSoftBorder
                            : palette.hairline,
                        width: 0.8,
                      ),
                    ),
                    child: Text(
                      '$s-$e',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: active ? FontWeight.w600 : FontWeight.w400,
                        color: active
                            ? palette.accentText
                            : palette.textSecondary,
                      ),
                    ),
                  ),
                );
              }),
              ),
            ),
          ],
          const SizedBox(height: 16),
          if (widget.isLoading && widget.totalCount <= 0)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 28),
              child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
            )
          else if (widget.totalCount <= 0)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 28),
              child: Center(
                child: Text(
                  'Musim ini belum tayang',
                  style: TextStyle(
                    fontSize: 13,
                    color: palette.textTertiary,
                  ),
                ),
              ),
            )
          else
            LayoutBuilder(
              builder: (BuildContext context, BoxConstraints constraints) {
                final int columns = (constraints.maxWidth / 76)
                    .floor()
                    .clamp(5, 8);
                final int count = endEp - startEp + 1;
                return GridView.builder(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  itemCount: count,
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: columns,
                    mainAxisSpacing: 10,
                    crossAxisSpacing: 10,
                    mainAxisExtent: 42,
                  ),
                  itemBuilder: (BuildContext context, int i) {
                    final int ep = startEp + i;
                    final bool active = ep == widget.selectedEpisode;
                    return Material(
                      color: active
                          ? palette.episodeSelectedBg
                          : palette.surfaceMuted,
                      borderRadius: BorderRadius.circular(10),
                      clipBehavior: Clip.antiAlias,
                      child: InkWell(
                        onTap: () => widget.onSelectEpisode(ep),
                        focusNode: i == 0 ? _firstGridFocus : null,
                        onLongPress: () {
                          final List<EpisodeInfo>? list = widget.episodes;
                          final void Function(EpisodeInfo)? download =
                              widget.onDownloadEpisode;
                          if (download == null ||
                              list == null ||
                              ep - 1 >= list.length) {
                            return;
                          }
                          download(list[ep - 1]);
                        },
                        child: Center(
                          child: Text(
                            '$ep',
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: active
                                  ? FontWeight.w700
                                  : FontWeight.w500,
                              color: active
                                  ? palette.episodeSelectedFg
                                  : palette.textPrimary,
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                );
              },
            ),
        ],
      ),
    );
  }
}

class _DesktopSeasonBar extends StatefulWidget {
  const _DesktopSeasonBar({
    required this.seasons,
    required this.selectedIndex,
    required this.onSelect,
    required this.downTarget,
  });

  final List<SeasonInfo> seasons;
  final int selectedIndex;
  final ValueChanged<int> onSelect;

  /// Penerima untuk tombol ↓ di state terlipat (bar interval / grid pemilihan episode).
  final FocusNode downTarget;

  @override
  State<_DesktopSeasonBar> createState() => _DesktopSeasonBarState();
}

class _DesktopSeasonBarState extends State<_DesktopSeasonBar> {
  bool _expanded = false;

  /// Kartu pertama di grid kartu musim setelah dilipat: tanda ↓ di judul terlipat akan jatuh ke sini.
  final FocusNode _firstSeasonFocus = FocusNode(debugLabel: 'season.first');

  @override
  void dispose() {
    _firstSeasonFocus.dispose();
    super.dispose();
  }

  bool _fitsSingleRow(double maxWidth, TextDirection direction) {
    double total = 0;
    for (int i = 0; i < widget.seasons.length; i++) {
      final TextPainter tp = TextPainter(
        text: TextSpan(
          text: episodeUi(widget.seasons[i].title),
          style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
        ),
        maxLines: 1,
        textDirection: direction,
      )..layout();
      total += tp.width + 28; // Padding dalam 14px di kiri dan kanan
      if (i > 0) {
        total += 8;
      }
      if (total > maxWidth) {
        return false;
      }
    }
    return true;
  }

  @override
  Widget build(BuildContext context) {
    final DetailPalette palette = DetailPalette.of(context);
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        final TextDirection direction = Directionality.of(context);
        if (_fitsSingleRow(constraints.maxWidth, direction)) {
          return _DownTo(
            target: widget.downTarget,
            child: Row(
              children: <Widget>[
                for (int i = 0; i < widget.seasons.length; i++) ...<Widget>[
                  if (i > 0) const SizedBox(width: 8),
                  _seasonChip(i, palette),
                ],
              ],
            ),
          );
        }
        return _buildCollapsible(context, constraints.maxWidth, palette);
      },
    );
  }

  Widget _seasonChip(int index, DetailPalette palette) {
    final bool active = index == widget.selectedIndex;
    return InkWell(
      onTap: () => widget.onSelect(index),
      borderRadius: BorderRadius.circular(999),
      child: Container(
        height: 34,
        padding: const EdgeInsets.symmetric(horizontal: 14),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(999),
          color: active ? palette.chipSelectedBg : palette.surfaceMuted,
        ),
        child: Text(
          episodeUi(widget.seasons[index].title),
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: active ? FontWeight.w700 : FontWeight.w500,
            color: active ? palette.chipSelectedFg : palette.textSecondary,
          ),
        ),
      ),
    );
  }

  Widget _buildCollapsible(
    BuildContext context,
    double maxWidth,
    DetailPalette palette,
  ) {
    final int safeIndex = widget.selectedIndex.clamp(
      0,
      widget.seasons.length - 1,
    );
    final SeasonInfo current = widget.seasons[safeIndex];
    final int columns = (maxWidth / 140).floor().clamp(3, 6);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        _DownTo(
          target: _expanded ? _firstSeasonFocus : widget.downTarget,
          child: Material(
            color: palette.surfaceMuted,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
              side: BorderSide(
                color: palette.hairline,
                width: 0.8,
              ),
            ),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: () => setState(() => _expanded = !_expanded),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                child: Row(
                  children: <Widget>[
                    Icon(
                      Icons.layers_outlined,
                      size: 16,
                      color: palette.accentText,
                    ),
                    const SizedBox(width: 8),
                    Text(
                      'Multi Musim',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: palette.textPrimary,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: palette.accentSoft,
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        'Total ${widget.seasons.length} musim',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: palette.accentText,
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        current.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.right,
                        style: TextStyle(
                          fontSize: 12.5,
                          color: palette.textSecondary,
                        ),
                      ),
                    ),
                    const SizedBox(width: 4),
                    Icon(
                      _expanded
                          ? Icons.keyboard_arrow_up_rounded
                          : Icons.keyboard_arrow_down_rounded,
                      size: 18,
                      color: palette.textSecondary,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        if (_expanded) ...<Widget>[
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: palette.surfaceMuted,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: palette.hairline,
                width: 0.8,
              ),
            ),
            child: GridView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: widget.seasons.length,
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: columns,
                mainAxisSpacing: 8,
                crossAxisSpacing: 8,
                mainAxisExtent: 62,
              ),
              itemBuilder: (BuildContext context, int index) {
                final SeasonInfo item = widget.seasons[index];
                final bool active = index == safeIndex;
                return Material(
                  color: active ? palette.accentSoft : palette.surface,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                    side: BorderSide(
                      color: active
                          ? palette.accentSoftBorder
                          : palette.hairline,
                      width: 0.8,
                    ),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    focusNode: index == 0 ? _firstSeasonFocus : null,
                    onTap: () {
                      widget.onSelect(index);
                      setState(() => _expanded = false);
                    },
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 8,
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: <Widget>[
                          Text(
                            item.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: active
                                  ? FontWeight.w700
                                  : FontWeight.w600,
                              color: active
                                  ? palette.accentText
                                  : palette.textPrimary,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            active
                                ? 'Menjelajah · total ${item.episodeCount} episode'
                                : 'Total ${item.episodeCount} episode',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11,
                              color: active
                                  ? palette.accentText.withValues(alpha: 0.85)
                                  : palette.textTertiary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ],
    );
  }
}

/// Mengubah "tekan ↓" secara eksplisit menjadi "Fokus pindah ke node lain".
///
/// Remote di TV menuntut berjalan berjenjang: musim → rentang cepat → grid pilih episode. Ketiganya ada di widget
/// di dalam subtree, traversal geometri murni sering tidak sanggup melewati (grid hasil render setelah ganti musim paling terlihat), karena itu di sini
/// Memakai lapisan pembungkus skipTraversal mendengarkan bubble tombol node anak, kena ↓ langsung menyerahkan fokus.
class _DownTo extends StatelessWidget {
  const _DownTo({required this.target, required this.child});

  final FocusNode target;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: (FocusNode node, KeyEvent event) {
        if (event is! KeyDownEvent ||
            event.logicalKey != LogicalKeyboardKey.arrowDown) {
          return KeyEventResult.ignored;
        }
        // Target tidak terattach ke tree (section versi ini tidak dirender, misal saat hanya satu halaman tidak ada bar interval)
        // Tidak boleh menekan tombol: serahkan kembali untuk traversal geometri default.
        if (!target.canRequestFocus || target.context == null) {
          return KeyEventResult.ignored;
        }
        target.requestFocus();
        return KeyEventResult.handled;
      },
      child: child,
    );
  }
}
