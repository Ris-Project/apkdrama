import 'package:openhongguo/openhongguo.dart';

import '../models/catalog.dart';
import '../models/drama.dart';
import '../utils/zh_ui.dart';
import 'mappers.dart';

/// Papan peringkat SDK → halaman papan peringkat App.
///
/// `contents` dari server adalah direktori dua tingkat "konten → papan", implementasi lama memipihkannya menjadi satu layer
/// Tab, sehingga papan peringkat bernama sama di bawah "Semua / Drama" (papan rekomendasi, papan tren) muncul dua kali di atas
/// sekali; konten seperti "Aktor" yang tidak punya papan level dua bahkan tidak menghasilkan satu Tab pun, seluruh blok papan
/// tidak terjangkau. Di sini info dua tingkat dipertahankan:
///
/// - Setiap (konten, papan peringkat) di-expand menjadi satu [RankTab], membawa [RankTab.contentLabel];
/// - Konten tanpa papan peringkat level dua tetap diberi satu Tab ([RankTab.boardId] kosong);
/// - [RankTab.selected] menuntut konten dan papan peringkat **cocok bersamaan**, Tab level satu memakai
///   [RankTab.contentSelected]。
RankPage rankPageFromRanking(ShortRanking ranking) {
  // Content/board dari server lebih dapat dipercaya daripada is_selected di selector.
  final bool echoContent = ranking.content.isNotEmpty;
  final List<RankTab> tabs = <RankTab>[];
  for (final RankContent content in ranking.contents) {
    final bool contentSelected =
        echoContent ? content.id == ranking.content : content.selected;
    final String contentLabel = zhUi(_labelOf(content.name, fallback: 'Semua'));
    if (content.boards.isEmpty) {
      tabs.add(
        RankTab(
          label: contentLabel,
          contentLabel: contentLabel,
          contentId: content.id,
          contentSelected: contentSelected,
          selected: contentSelected,
        ),
      );
      continue;
    }
    for (final RankBoard board in content.boards) {
      // Saat secara eksplisit meminta suatu papan peringkat, is_selected untuk konten lain di bawah kategori yang sama tidak selalu direset,
      // Jadi ada echo, pakai echo sebagai acuan.
      final bool boardSelected = ranking.board.isNotEmpty
          ? board.id == ranking.board
          : board.selected;
      tabs.add(
        RankTab(
          label: zhUi(_labelOf(board.name, fallback: contentLabel)),
          contentLabel: contentLabel,
          contentId: content.id,
          boardId: board.id,
          contentSelected: contentSelected,
          selected: contentSelected && boardSelected,
        ),
      );
    }
  }
  return RankPage(
    tabs: tabs,
    entries: <RankEntry>[
      for (final (int index, RankItem item) in ranking.items.indexed)
        _entryFromItem(item, index),
    ],
    contentId: ranking.content,
    boardId: ranking.board,
  );
}

/// Baris papan peringkat → [RankEntry].
///
/// Peringkat memakai position (peringkat halaman, mulai dari 1) bukan rank (nomor server): baris promosi
/// pengulangan berurutan, papan rekomendasi personal, papan reservasi bisa seluruhnya 0 — v1.1.0 menampilkan 1,1,2,3... dan seluruh 0
/// akar masalahnya. Saat position tidak normal fallback ke rank, lalu fallback ke urutan baris.
RankEntry _entryFromItem(RankItem item, int index) {
  final int rank = item.position > 0
      ? item.position
      : (item.rank > 0 ? item.rank : index + 1);
  // actorId di baris aktor mungkin tidak ada (data lama hanya memberi nama), dalam kasus ini 'tanpa drama + ada nama aktor'
  // Baris aktor tidak akan pernah mencampurkan drama pendek, drama tetap null.
  final bool actorRow =
      item.actorId.isNotEmpty || (item.seriesId.isEmpty && item.actor.isNotEmpty);
  return RankEntry(
    rank: rank,
    drama: actorRow || item.seriesId.isEmpty ? null : _dramaOf(item),
    score: item.score,
    actor: item.actor,
    actorId: item.actorId,
    avatarUrl: item.avatarUrl,
    intro: item.intro,
    details: item.details,
  );
}

Drama? _dramaOf(RankItem item) {
  return dramaFromSummary(
    SeriesSummary(
      id: item.seriesId,
      title: item.title,
      coverUrl: item.coverUrl,
    ),
  );
}

String _labelOf(String value, {required String fallback}) {
  final String trimmed = value.trim();
  return trimmed.isEmpty ? fallback : trimmed;
}
