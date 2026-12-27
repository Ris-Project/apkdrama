import 'package:flutter/material.dart';

import '../app_state/privacy_prefs.dart';
import '../app_state/search_history.dart';
import '../theme/app_colors.dart';
import '../widgets/ambient_glow.dart';
import '../widgets/page_header.dart';
import '../widgets/page_layout.dart';
import '../widgets/setting_tile.dart';
import '../widgets/settings_group.dart';

/// Membuka halaman setelan privasi.
void openPrivacySettings(BuildContext context) {
  Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (BuildContext _) => const PrivacySettingsScreen(),
    ),
  );
}

/// Halaman setelan privasi: mengontrol toggle telemetri anonim, melihat janji privasi, membersihkan riwayat pencarian lokal.
class PrivacySettingsScreen extends StatelessWidget {
  const PrivacySettingsScreen({super.key});

  Future<void> _confirmClearSearchHistory(BuildContext context) async {
    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext dialogContext) {
        return AlertDialog(
          title: const Text('Kosongkan Riwayat Pencarian'),
          content: const Text('Semua kata kunci pencarian tersimpan di perangkat akan dihapus, tidak bisa dibatalkan.'),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('Batal'),
            ),
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('Kosongkan'),
            ),
          ],
        );
      },
    );
    if (confirmed != true) {
      return;
    }
    await clearSearchHistory();
    if (!context.mounted) {
      return;
    }
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(const SnackBar(content: Text('Riwayat pencarian dikosongkan')));
  }

  Future<void> _resetInstallId(BuildContext context) async {
    await resetAnonymousInstallId();
    if (!context.mounted) {
      return;
    }
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(const SnackBar(content: Text('ID anonim sudah direset')));
  }

  @override
  Widget build(BuildContext context) {
    final AppColors colors = context.colors;
    final double horizontal = horizontalPagePadding(context);

    return Scaffold(
      backgroundColor: colors.page,
      body: AmbientGlow(
        child: Column(
          children: <Widget>[
            const PageHeader(title: 'Setelan Privasi'),
            Expanded(
              child: ListView(
                padding: EdgeInsets.fromLTRB(horizontal, 10, horizontal, 28),
                children: <Widget>[
                  _TelemetryCard(onResetId: () => _resetInstallId(context)),
                  const SizedBox(height: 16),
                  const _PrivacyNoticeCard(),
                  const SizedBox(height: 16),
                  ValueListenableBuilder<List<String>>(
                    valueListenable: searchHistory,
                    builder:
                        (BuildContext context, List<String> history, _) {
                          return SettingsGroup(
                            children: <Widget>[
                              SettingTile(
                                icon: Icons.history_rounded,
                                title: 'Kosongkan Riwayat Pencarian',
                                value: history.isEmpty
                                    ? 'Belum ada catatan'
                                    : '${history.length} data',
                                showDivider: false,
                                onTap: history.isEmpty
                                    ? null
                                    : () => _confirmClearSearchHistory(context),
                              ),
                            ],
                          );
                        },
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _TelemetryCard extends StatelessWidget {
  const _TelemetryCard({required this.onResetId});

  final VoidCallback onResetId;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: telemetryEnabledNotifier,
      builder: (BuildContext context, bool enabled, _) {
        return SettingsGroup(
          children: <Widget>[
            SettingTile(
              icon: Icons.bar_chart_rounded,
              title: 'Statistik penggunaan anonim',
              trailing: Switch(
                value: enabled,
                onChanged: (bool value) => saveTelemetryEnabled(value),
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
            ),
            SettingTile(
              icon: Icons.refresh_rounded,
              title: 'Reset ID Anonim',
              value: 'Hanya untuk deduplikasi',
              showDivider: false,
              onTap: onResetId,
            ),
          ],
        );
      },
    );
  }
}

class _PrivacyNoticeCard extends StatelessWidget {
  const _PrivacyNoticeCard();

  @override
  Widget build(BuildContext context) {
    final AppColors colors = context.colors;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: colors.hairline, width: 0.8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            'Keterangan Data & Privasi',
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w700,
              color: colors.textPrimary,
            ),
          ),
          const SizedBox(height: 10),
          _bullet(
            colors,
            'Setelah"Statistik penggunaan anonim" aktif, hanya ID instalasi acak anonim, nomor versi aplikasi, platform OS, dan peristiwa dasar mulai/gagal yang dilaporkan, untuk memahami sebaran versi & mendiagnosis masalah.',
          ),
          const SizedBox(height: 8),
          _bullet(
            colors,
            'Tidak pernah mengumpulkan: riwayat tontonan, daftar favorit, kata kunci pencarian, akun & sandi WebDAV, nomor seri perangkat, atau info identitas pribadi apa pun.',
          ),
          const SizedBox(height: 8),
          _bullet(
            colors,
            'Semua riwayat & preferensi tontonan hanya tersimpan di perangkat(atau penyimpanan WebDAV yang kamu konfigurasi sendiri); mematikan saklar di atas langsung menghentikan semua pelaporan statistik.',
          ),
        ],
      ),
    );
  }

  Widget _bullet(AppColors colors, String text) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.only(top: 6, right: 8),
          child: Container(
            width: 5,
            height: 5,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: colors.accentText,
            ),
          ),
        ),
        Expanded(
          child: Text(
            text,
            style: TextStyle(
              fontSize: 12.5,
              height: 1.55,
              color: colors.textSecondary,
            ),
          ),
        ),
      ],
    );
  }
}
