import '../models/catalog.dart';

/// Kategori konten level satu: papan level dua di bawah contentId sama diurutkan menurut urutan server.
class RankContentGroup {
  RankContentGroup({required this.contentId, required this.label});

  final String contentId;
  final String label;
  final List<RankTab> boards = <RankTab>[];

  /// contentSelected dan selected keduanya menunjukkan kategori/peringkat yang sebenarnya dipilih server.
  bool get selected =>
      boards.any((RankTab b) => b.contentSelected || b.selected);
}

/// Menu Tab dari server: digabung menjadi kategori level satu menurut contentId, dan parse item highlight saat ini.
///
/// Server mengembalikan seluruh menu sekali (semua papan dari semua kategori), jadi saat ganti kategori memuat ulang masih bisa memakai
/// Menu sebelumnya menahan bar Tab. Prioritas highlight: ID yang benar-benar dipilih server, permintaan ini
/// ID, papan peringkat terakhir yang dilihat pada kategori tersebut, item terpilih yang ditandai server, item pertama.
class RankMenu {
  RankMenu._(this.groups);

  factory RankMenu.fromTabs(List<RankTab> tabs) {
    final List<RankContentGroup> groups = <RankContentGroup>[];
    for (final RankTab tab in tabs) {
      final int index = groups.indexWhere(
        (RankContentGroup group) => group.contentId == tab.contentId,
      );
      if (index >= 0) {
        groups[index].boards.add(tab);
      } else {
        groups.add(
          RankContentGroup(
            contentId: tab.contentId,
            label: tab.contentLabel.isEmpty ? 'Semua' : tab.contentLabel,
          )..boards.add(tab),
        );
      }
    }
    return RankMenu._(groups);
  }

  final List<RankContentGroup> groups;

  bool get isEmpty => groups.isEmpty;

  List<String> get contentLabels =>
      <String>[for (final RankContentGroup group in groups) group.label];

  List<String> get contentIds =>
      <String>[for (final RankContentGroup group in groups) group.contentId];

  RankContentGroup? groupAt(int index) {
    if (index < 0 || index >= groups.length) {
      return null;
    }
    return groups[index];
  }

  int contentIndex({required String served, required String requested}) {
    if (groups.isEmpty) {
      return 0;
    }
    int index = served.isEmpty
        ? -1
        : groups.indexWhere((RankContentGroup g) => g.contentId == served);
    if (index < 0 && requested.isNotEmpty) {
      index = groups.indexWhere((RankContentGroup g) => g.contentId == requested);
    }
    if (index < 0) {
      index = groups.indexWhere((RankContentGroup g) => g.selected);
    }
    return index < 0 ? 0 : index;
  }

  int boardIndex(
    int contentIndex, {
    required String served,
    required String requested,
    Map<String, String> known = const <String, String>{},
  }) {
    final RankContentGroup? group = groupAt(contentIndex);
    if (group == null || group.boards.isEmpty) {
      return 0;
    }
    final List<RankTab> boards = group.boards;
    int index = served.isEmpty
        ? -1
        : boards.indexWhere((RankTab b) => b.boardId == served);
    if (index < 0 && requested.isNotEmpty) {
      index = boards.indexWhere((RankTab b) => b.boardId == requested);
    }
    final String knownBoard = known[group.contentId] ?? '';
    if (index < 0 && knownBoard.isNotEmpty) {
      index = boards.indexWhere((RankTab b) => b.boardId == knownBoard);
    }
    if (index < 0) {
      index = boards.indexWhere((RankTab b) => b.selected);
    }
    return index < 0 ? 0 : index;
  }
}
