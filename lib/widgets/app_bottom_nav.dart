import 'package:flutter/material.dart';

import '../theme/app_colors.dart';

/// Data entri navigasi: [tab] adalah indeks halaman dalam IndexedStack AppShell.
/// Sidebar desktop punya 7 halaman (termasuk Papan Peringkat / Rilis Terbaru), navigasi bawah mobile hanya 5 halaman,
/// Tabel entri kedua sisi masing-masing dikelola sendiri, masing-masing dipetakan ke set indeks halaman sama, saling tidak memengaruhi.
class AppNavEntry {
  const AppNavEntry({
    required this.label,
    required this.icon,
    required this.selectedIcon,
    required this.tab,
  });

  final String label;
  final IconData icon;
  final IconData selectedIcon;
  final int tab;
}

class AppBottomNav extends StatelessWidget {
  const AppBottomNav({
    super.key,
    required this.index,
    required this.onChanged,
    this.focusNodes,
    this.onNavFocusChange,
  });

  final int index;
  final ValueChanged<int> onChanged;

  /// Node fokus yang dipegang eksternal (TV 'kembali' harus mengembalikan fokus ke navigasi).
  final List<FocusNode>? focusNodes;

  /// Callback saat item navigasi mendapatkan/kehilangan fokus, untuk lapisan luar menentukan 'apakah fokus sudah di navigasi'.
  final ValueChanged<bool>? onNavFocusChange;

  /// Indeks halaman harus konsisten dengan urutan IndexedStack anak AppShell:
  /// 0 Beranda / 1 Kategori / 2 Nonton Drama / 3 Papan Peringkat / 4 Terbaru / 5 Ikuti Drama / 6 Saya.
  /// Di mobile, tidak menampilkan 3, 4 (masih bisa masuk melalui entry point di halaman utama).
  static const List<AppNavEntry> entries = <AppNavEntry>[
    AppNavEntry(
      label: 'Beranda',
      icon: Icons.home_outlined,
      selectedIcon: Icons.home_rounded,
      tab: 0,
    ),
    AppNavEntry(
      label: 'Kategori',
      icon: Icons.grid_view_outlined,
      selectedIcon: Icons.grid_view_rounded,
      tab: 1,
    ),
    AppNavEntry(
      label: 'Nonton',
      icon: Icons.play_circle_outline_rounded,
      selectedIcon: Icons.play_circle_rounded,
      tab: 2,
    ),
    AppNavEntry(
      label: 'Mengikuti',
      icon: Icons.favorite_border_rounded,
      selectedIcon: Icons.favorite_rounded,
      tab: 5,
    ),
    AppNavEntry(
      label: 'Saya',
      icon: Icons.person_outline_rounded,
      selectedIcon: Icons.person_rounded,
      tab: 6,
    ),
  ];

  @override
  Widget build(BuildContext context) {
    final AppColors colors = context.colors;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.navBar,
        border: Border(top: BorderSide(color: colors.hairline, width: 0.8)),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.only(top: 6, bottom: 4),
          child: Row(
            children: <Widget>[
              for (final AppNavEntry entry in entries)
                Expanded(
                  child: _NavItem(
                    entry: entry,
                    selected: entry.tab == index,
                    onTap: () => onChanged(entry.tab),
                    focusNode: focusNodes?[entry.tab],
                    onFocusChange: onNavFocusChange,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _NavItem extends StatelessWidget {
  const _NavItem({
    required this.entry,
    required this.selected,
    required this.onTap,
    this.focusNode,
    this.onFocusChange,
  });

  final FocusNode? focusNode;
  final ValueChanged<bool>? onFocusChange;

  final AppNavEntry entry;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final AppColors colors = context.colors;
    // Tab aktif selalu memakai oranye merek cerah (gaya Melolo), bukan versi
    // gelap merek; tab lain abu netral agar kontras tab aktif maksimal.
    final Color color = selected ? colors.brand : colors.textTertiary;

    return Semantics(
      button: true,
      selected: selected,
      label: entry.label,
      child: InkWell(
        onTap: onTap,
        focusNode: focusNode,
        onFocusChange: onFocusChange,
        borderRadius: BorderRadius.circular(12),
        child: SizedBox(
          height: 48,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: <Widget>[
              AnimatedScale(
                scale: selected ? 1.05 : 1,
                duration: const Duration(milliseconds: 180),
                curve: Curves.easeOutCubic,
                child: Icon(
                  selected ? entry.selectedIcon : entry.icon,
                  size: 23,
                  color: color,
                ),
              ),
              const SizedBox(height: 3),
              AnimatedDefaultTextStyle(
                duration: const Duration(milliseconds: 180),
                style: TextStyle(
                  fontSize: 10.5,
                  height: 1.1,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  color: color,
                ),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(entry.label, maxLines: 1),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
