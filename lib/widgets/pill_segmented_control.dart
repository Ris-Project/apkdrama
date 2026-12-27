import 'package:flutter/material.dart';

import '../theme/app_colors.dart';

/// Kontrol segmen kapsul: track dasar abu-abu + thumb putih menggeser, dua segmen kiri-kanan (bisa di-extend multi-segmen).
///
/// Thumb memakai [AppColors.surface] (mode terang putih murni, mode gelap warna kartu) dengan bayangan kecil,
/// Track memakai surfaceMuted, satu keluarga permukaan netral dengan baris setelan lain (toggle dll).
class PillSegmentedControl extends StatelessWidget {
  const PillSegmentedControl({
    super.key,
    required this.labels,
    required this.selectedIndex,
    required this.onSelected,
    this.segmentWidth = 64,
  });

  final List<String> labels;
  final int selectedIndex;
  final ValueChanged<int> onSelected;

  /// Lebar setiap paragraf (lebar ibu jari). Opsi tiga karakter (seperti 'Pra-rilis') 64 sudah cukup.
  final double segmentWidth;

  static const double _height = 30;
  static const double _padding = 3;

  @override
  Widget build(BuildContext context) {
    final AppColors colors = context.colors;
    return Container(
      padding: const EdgeInsets.all(_padding),
      decoration: BoxDecoration(
        color: colors.surfaceMuted,
        borderRadius: BorderRadius.circular(999),
      ),
      child: SizedBox(
        width: segmentWidth * labels.length,
        height: _height,
        child: Stack(
          children: <Widget>[
            AnimatedPositioned(
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOutCubic,
              left: segmentWidth * selectedIndex,
              top: 0,
              width: segmentWidth,
              height: _height,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: colors.surface,
                  borderRadius: BorderRadius.circular(999),
                  boxShadow: <BoxShadow>[
                    BoxShadow(
                      color: colors.shadow,
                      blurRadius: 6,
                      offset: const Offset(0, 1),
                    ),
                  ],
                ),
              ),
            ),
            Row(
              children: <Widget>[
                for (int i = 0; i < labels.length; i++)
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => onSelected(i),
                    child: Semantics(
                      button: true,
                      selected: i == selectedIndex,
                      label: labels[i],
                      child: SizedBox(
                        width: segmentWidth,
                        height: _height,
                        child: Center(
                          child: Text(
                            labels[i],
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: i == selectedIndex
                                  ? FontWeight.w600
                                  : FontWeight.w400,
                              color: i == selectedIndex
                                  ? colors.textPrimary
                                  : colors.textSecondary,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
