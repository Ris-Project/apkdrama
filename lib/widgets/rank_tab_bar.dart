import 'package:flutter/material.dart';

import 'soft_chip.dart';
import 'underline_tabs.dart';

/// Tab dua tingkat papan peringkat: level satu kategori konten (kapsul geser horizontal), level dua papan di bawah kategori itu (garis bawah).
///
/// Saat hanya satu kategori atau hanya satu papan, level satu terkait disembunyikan, menghindari bar pilihan satu item tanpa makna.
class RankTabBar extends StatelessWidget {
  const RankTabBar({
    super.key,
    required this.contentLabels,
    required this.contentIds,
    required this.selectedContentIndex,
    required this.onContentSelected,
    required this.boardLabels,
    required this.boardIds,
    required this.selectedBoardIndex,
    required this.onBoardSelected,
  });

  final List<String> contentLabels;
  final List<String> contentIds;
  final int selectedContentIndex;
  final ValueChanged<String> onContentSelected;

  final List<String> boardLabels;
  final List<String> boardIds;
  final int selectedBoardIndex;

  /// Callback untuk papan peringkat tingkat dua membawa kategori kontennya, sehingga permintaan tidak kehilangan ID tingkat satu saat beralih.
  final void Function(String contentId, String boardId) onBoardSelected;

  @override
  Widget build(BuildContext context) {
    final bool hasContents = contentLabels.length > 1;
    final bool hasBoards = boardLabels.length > 1;
    final String contentId = selectedContentIndex >= 0 &&
            selectedContentIndex < contentIds.length
        ? contentIds[selectedContentIndex]
        : '';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        if (hasContents)
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.only(left: 2, bottom: 8),
            child: Row(
              children: <Widget>[
                for (int i = 0; i < contentLabels.length; i++)
                  Padding(
                    padding: EdgeInsets.only(
                      right: i == contentLabels.length - 1 ? 0 : 8,
                    ),
                    child: SoftChip(
                      label: contentLabels[i],
                      selected: i == selectedContentIndex,
                      dense: true,
                      onTap: () => onContentSelected(contentIds[i]),
                    ),
                  ),
              ],
            ),
          ),
        if (hasBoards)
          UnderlineTabs(
            labels: boardLabels,
            selectedIndex: selectedBoardIndex,
            dense: true,
            spacing: 20,
            onChanged: (int index) {
              if (index < 0 || index >= boardIds.length) {
                return;
              }
              onBoardSelected(contentId, boardIds[index]);
            },
          ),
      ],
    );
  }
}
