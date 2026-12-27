import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../theme/app_colors.dart';

/// Teks nilai maksimal menempati proporsi lebar tersedia baris itu: melebihi dipotong elipsis,
/// menghindari nilai panjang di layar sempit (alamat repo / domain situs resmi) menghimpit judul habis.
const double _maxValueWidthFactor = 0.55;

/// Jarak kanan nilai / placeholder panah, untuk menebak balik lebar yang tersedia bagi nilai.
const double _trailingChrome = 4 + 19;

/// Apapun panjang nilai, lebar minimal yang tetap dipertahankan judul (di layar sempit tidak sampai hilang total).
const double _minTitleWidth = 48;

class SettingTile extends StatelessWidget {
  const SettingTile({
    super.key,
    required this.icon,
    required this.title,
    this.value,
    this.onTap,
    this.showDivider = true,
    this.iconSize = 20,
    this.trailing,
  });

  final IconData icon;
  final String title;
  final String? value;
  final VoidCallback? onTap;
  final bool showDivider;
  final double iconSize;

  /// Replaces the default value + chevron, e.g. with a switch.
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final AppColors colors = context.colors;
    return Column(
      children: <Widget>[
        InkWell(
          onTap: onTap,
          child: SizedBox(
            height: 54,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: LayoutBuilder(
                builder: (BuildContext context, BoxConstraints constraints) {
                  // Lebar yang tersedia: lebar baris dikurangi ikon, judul minimum yang dipertahankan, dan panah kanan,
                  // lalu diambil yang lebih kecil dengan batas proporsi, keduanya tidak akan membuat Row meluap.
                  final double valueLimit = math.min(
                    constraints.maxWidth * _maxValueWidthFactor,
                    math.max(
                      0,
                      constraints.maxWidth -
                          iconSize -
                          14 -
                          _minTitleWidth -
                          _trailingChrome,
                    ),
                  );
                  return Row(
                    children: <Widget>[
                      Icon(
                        icon,
                        size: iconSize,
                        color: colors.textPrimary.withValues(alpha: 0.86),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 14.5,
                            height: 1.3,
                            color: colors.textPrimary,
                          ),
                        ),
                      ),
                      // Nilai + panah harus menempel di kanan: judul pakai Expanded untuk mengisi sisa lebar,
                      // Batasi nilai dengan lebar maksimum yang diizinkan, jika tidak, keduanya dengan flex:1 akan membagi ruang secara merata,
                      // Mendorong nilai dan panah ke tengah kartu (terutama terlihat di jendela Windows lebar).
                      // Batas atas dihitung dari lebar aktual yang tersedia, tidak akan melebar meski di dalam container sempit.
                      if (trailing != null)
                        trailing!
                      else ...<Widget>[
                        if (value != null) ...<Widget>[
                          ConstrainedBox(
                            constraints: BoxConstraints(maxWidth: valueLimit),
                            child: Text(
                              value!,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12,
                                height: 1.2,
                                color: colors.textSecondary,
                              ),
                            ),
                          ),
                          const SizedBox(width: 4),
                        ],
                        Icon(
                          Icons.chevron_right_rounded,
                          size: 19,
                          color: colors.textTertiary,
                        ),
                      ],
                    ],
                  );
                },
              ),
            ),
          ),
        ),
        if (showDivider)
          Divider(
            height: 0.8,
            thickness: 0.8,
            indent: 50,
            endIndent: 16,
            color: colors.hairline,
          ),
      ],
    );
  }
}
