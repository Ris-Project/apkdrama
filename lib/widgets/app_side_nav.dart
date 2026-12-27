import 'package:flutter/material.dart';

import '../theme/app_colors.dart';
import 'app_bottom_nav.dart';

/// Navigasi kiri jendela lebar desktop (≥720): permukaan liquid glass + keadaan terpilih kapsul.
///
/// Entri lebih banyak dari navigasi bawah mobile: "Papan Peringkat / Rilis Terbaru" dua halaman tambahan; [AppNavEntry.tab]
/// Dipetakan ke indeks halaman IndexedStack AppShell (0 Beranda ... 6 Saya).
/// Warna semuanya lewat token [AppColors], mode terang-gelap berbagi logika pengambilan warna yang sama:
/// Teks terpilih memakai accentText, ikon terpilih memakai brand, konsisten dengan sidebar lama.
class AppSideNav extends StatelessWidget {
  const AppSideNav({
    super.key,
    required this.index,
    required this.onChanged,
    this.focusNodes,
    this.onNavFocusChange,
    this.collapsed = false,
    this.onToggleCollapse,
  });

  final int index;
  final ValueChanged<int> onChanged;
  final List<FocusNode>? focusNodes;
  final ValueChanged<bool>? onNavFocusChange;

  /// State yang diciutkan hanya menampilkan ikon (tombol bawah untuk beralih, status dipegang oleh AppShell).
  final bool collapsed;
  final VoidCallback? onToggleCollapse;

  static const double width = 178;
  static const double collapsedWidth = 76;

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
      label: 'Peringkat',
      icon: Icons.emoji_events_outlined,
      selectedIcon: Icons.emoji_events_rounded,
      tab: 3,
    ),
    AppNavEntry(
      label: 'Pembaruan Terbaru',
      icon: Icons.schedule_outlined,
      selectedIcon: Icons.schedule_rounded,
      tab: 4,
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
    final bool isDark = context.isDark;
    // Kaca palsu: Gradien warna hangat transparan setengah menutupi cahaya di casing (AppShell lebar jendela).
    // AmbientGlowBackdrop). Jangan gunakan BackdropFilter blur sejati — di belakang hanya
    // Efek cahaya statis, blur sebenarnya perlu dihitung ulang setiap frame untuk animasi penutupan dan pemilihan cepat, akan menyebabkan frame drop.
    return AnimatedContainer(
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOut,
          width: collapsed ? collapsedWidth : width,
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: isDark
                  ? <Color>[
                      colors.surfaceMuted.withValues(alpha: 0.58),
                      colors.page.withValues(alpha: 0.42),
                    ]
                  : <Color>[
                      const Color(0xFFFFFCFA).withValues(alpha: 0.62),
                      const Color(0xFFFFF0E6).withValues(alpha: 0.38),
                    ],
            ),
            border: Border(
              right: BorderSide(
                color: isDark
                    ? Colors.white.withValues(alpha: 0.10)
                    : Colors.white.withValues(alpha: 0.65),
              ),
            ),
          ),
          child: SafeArea(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Padding(
                  padding: EdgeInsets.fromLTRB(
                    collapsed ? 0 : 18,
                    16,
                    collapsed ? 0 : 18,
                    20,
                  ),
                  child: Image.asset(
                    'assets/images/logo-transparent.png',
                    width: collapsed ? 36 : 44,
                    height: collapsed ? 36 : 44,
                    alignment:
                        collapsed ? Alignment.center : Alignment.centerLeft,
                  ),
                ),
                for (final AppNavEntry entry in entries)
                  _SideNavItem(
                    entry: entry,
                    selected: entry.tab == index,
                    collapsed: collapsed,
                    onTap: () => onChanged(entry.tab),
                    focusNode: focusNodes?[entry.tab],
                    onFocusChange: onNavFocusChange,
                  ),
                const Spacer(),
                if (onToggleCollapse != null)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
                    child: Tooltip(
                      message: collapsed ? 'Buka Sidebar' : 'Tutup Sidebar',
                      child: Material(
                        color: Colors.transparent,
                        child: InkWell(
                        onTap: onToggleCollapse,
                        customBorder: const StadiumBorder(),
                        child: Padding(
                          padding:
                              const EdgeInsets.symmetric(vertical: 9),
                          child: Row(
                            mainAxisAlignment: collapsed
                                ? MainAxisAlignment.center
                                : MainAxisAlignment.start,
                            children: <Widget>[
                              Icon(
                                collapsed
                                    ? Icons.keyboard_double_arrow_right_rounded
                                    : Icons.keyboard_double_arrow_left_rounded,
                                size: 20,
                                color: colors.textSecondary,
                              ),
                              if (!collapsed) ...<Widget>[
                                const SizedBox(width: 8),
                                Flexible(
                                  child: Text(
                                    'Tutup',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 13,
                                      color: colors.textSecondary,
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        );
  }
}

class _SideNavItem extends StatelessWidget {
  const _SideNavItem({
    required this.entry,
    required this.selected,
    required this.onTap,
    this.collapsed = false,
    this.focusNode,
    this.onFocusChange,
  });

  final AppNavEntry entry;
  final bool selected;
  final VoidCallback onTap;

  /// Mode diciutkan: hanya ikon di tengah, label dipindah ke Tooltip.
  final bool collapsed;
  final FocusNode? focusNode;
  final ValueChanged<bool>? onFocusChange;

  @override
  Widget build(BuildContext context) {
    final AppColors colors = context.colors;
    final bool isDark = context.isDark;
    final Color iconColor = selected ? colors.brand : colors.textSecondary;
    final Color textColor = selected ? colors.accentText : colors.textSecondary;

    // Capsule drawn with DecoratedBox instead of Ink: Ink's boxShadow is overridden by Material
    // Potong ke dalam kotak item, bayangan hanya muncul di dalam kartu kotak, putus di bagian luar. DecoratedBox
    // Jangan crop, bayangan baru bisa menyebar di sepanjang kontur kapsul; klik dan ripple datang dari atas
    // Material transparan + InkWell yang menangani.
    final Widget capsule = DecoratedBox(
      decoration: BoxDecoration(
        gradient: selected
            ? LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: isDark
                    ? <Color>[
                        Colors.white.withValues(alpha: 0.17),
                        Colors.white.withValues(alpha: 0.07),
                      ]
                    : <Color>[
                        Colors.white.withValues(alpha: 0.88),
                        Colors.white.withValues(alpha: 0.55),
                      ],
              )
            : null,
        borderRadius: BorderRadius.circular(999),
        border: selected
            ? Border.all(
                color: isDark
                    ? Colors.white.withValues(alpha: 0.22)
                    : Colors.white.withValues(alpha: 0.95),
              )
            : null,
        boxShadow: selected
            ? <BoxShadow>[
                // Prototipe proyeksi: 0 10px 26px rgba(brandDeep, .16)
                BoxShadow(
                  color: isDark
                      ? Colors.black.withValues(alpha: 0.45)
                      : colors.brandDeep.withValues(alpha: 0.16),
                  blurRadius: 26,
                  offset: const Offset(0, 10),
                ),
                // Tambahkan ring cahaya lembut tanpa pergeseran untuk membuat kapsel memiliki efek cahaya di semua sisi, bukan hanya di tepi bawah.
                BoxShadow(
                  color: isDark
                      ? colors.brand.withValues(alpha: 0.10)
                      : colors.brandDeep.withValues(alpha: 0.08),
                  blurRadius: 12,
                ),
              ]
            : null,
      ),
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: collapsed ? 0 : 11,
          vertical: 12,
        ),
        child: Row(
          mainAxisAlignment:
              collapsed ? MainAxisAlignment.center : MainAxisAlignment.start,
          children: <Widget>[
            Icon(
              selected ? entry.selectedIcon : entry.icon,
              size: 19,
              color: iconColor,
            ),
            if (!collapsed) ...<Widget>[
              const SizedBox(width: 11),
              Flexible(
                child: Text(
                  entry.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                    color: textColor,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
    final Widget tappable = Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        focusNode: focusNode,
        onFocusChange: onFocusChange,
        customBorder: const StadiumBorder(),
        hoverColor: isDark
            ? Colors.white.withValues(alpha: 0.08)
            : Colors.white.withValues(alpha: 0.45),
        child: capsule,
      ),
    );
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
      child: Semantics(
        button: true,
        selected: selected,
        label: entry.label,
        child: collapsed
            ? Tooltip(message: entry.label, child: tappable)
            : tappable,
      ),
    );
  }
}
