import 'package:flutter/material.dart';

import '../models/catalog.dart';
import '../models/drama.dart';
import 'rank_entry_tile.dart';

/// Jumlah kolom papan peringkat: ponsel satu kolom, ≥720 dua kolom, ≥1160 tiga kolom.
int rankColumns(double width) {
  if (width >= 1160) {
    return 3;
  }
  return width >= 720 ? 2 : 1;
}

/// Daftar entri papan: entri disusun horizontal menjadi banyak kolom menurut lebar kolom.
///
/// Tiap baris dirender menurut tipenya sendiri: baris aktor berupa daftar avatar bulat dan tidak bisa diklik, baris drama membuka detail drama.
class RankEntriesSliver extends StatelessWidget {
  const RankEntriesSliver({
    super.key,
    required this.entries,
    required this.horizontalPadding,
    this.onOpen,
  });

  final List<RankEntry> entries;
  final double horizontalPadding;

  /// Callback klik baris drama pendek; baris aktor selalu tidak bisa diklik.
  final void Function(RankEntry entry)? onOpen;

  @override
  Widget build(BuildContext context) {
    final int columns = rankColumns(MediaQuery.sizeOf(context).width);
    return SliverPadding(
      padding: EdgeInsets.fromLTRB(horizontalPadding, 6, horizontalPadding, 0),
      sliver: SliverList(
        delegate: SliverChildBuilderDelegate((BuildContext context, int index) {
          final int start = index * columns;
          return Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                for (int j = start; j < start + columns; j++) ...<Widget>[
                  Expanded(
                    child: j < entries.length
                        ? _tile(entries[j])
                        : const SizedBox.shrink(),
                  ),
                  if (j < start + columns - 1) const SizedBox(width: 18),
                ],
              ],
            ),
          );
        }, childCount: (entries.length + columns - 1) ~/ columns),
      ),
    );
  }

  Widget _tile(RankEntry entry) {
    if (entry.isActor) {
      return ActorRankTile(entry: entry);
    }
    // Baris tanpa data episode tidak bisa membuka detail, sudah difilter oleh pemanggil, di sini fallback tidak merender baris kosong.
    final Drama? drama = entry.drama;
    if (drama == null) {
      return const SizedBox.shrink();
    }
    return DramaRankTile(
      entry: entry,
      drama: drama,
      onTap: onOpen == null ? null : () => onOpen!(entry),
    );
  }
}
