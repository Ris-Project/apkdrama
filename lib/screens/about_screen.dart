import 'package:flutter/material.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../app_state/project_info.dart';
import '../services/external_link.dart';
import '../theme/app_colors.dart';
import '../widgets/ambient_glow.dart';
import '../widgets/app_pill_button.dart';
import '../widgets/page_header.dart';
import '../widgets/page_layout.dart';
import '../widgets/setting_tile.dart';

/// "Tentang Kami": info proyek, alamat repo open source, penulis dan pintu masuk Star.
class AboutScreen extends StatefulWidget {
  const AboutScreen({super.key});

  @override
  State<AboutScreen> createState() => _AboutScreenState();
}

class _AboutScreenState extends State<AboutScreen> {
  String _version = '';

  @override
  void initState() {
    super.initState();
    _loadVersion();
  }

  /// Nomor versi yang sebenarnya; di lingkungan pengujian / plugin tidak terdaftar, secara diam-diam turun level ke nilai kosong (tidak menampilkan versi).
  Future<void> _loadVersion() async {
    try {
      final PackageInfo info = await PackageInfo.fromPlatform();
      if (mounted) {
        setState(() => _version = info.version);
      }
    } catch (_) {
      // MissingPluginException: testing environment, tetapkan nilai null.
    }
  }

  @override
  Widget build(BuildContext context) {
    final AppColors colors = context.colors;
    final double horizontal = horizontalFormPadding(context);

    return Scaffold(
      backgroundColor: colors.page,
      body: AmbientGlow(
        child: Column(
          children: <Widget>[
            const PageHeader(title: 'Tentang Kami'),
            Expanded(
              child: ListView(
                padding: EdgeInsets.fromLTRB(horizontal, 10, horizontal, 28),
                children: <Widget>[
                  const SizedBox(height: 18),
                  _BrandCard(version: _version),
                  const SizedBox(height: 20),
                  _InfoGroup(
                    children: <Widget>[
                      SettingTile(
                        icon: Icons.code_rounded,
                        title: 'Repositori Open Source',
                        value: projectRepoShort,
                        iconSize: 20,
                        onTap: () => openInBrowser(context, projectRepoUrl),
                      ),
                      SettingTile(
                        icon: Icons.language_rounded,
                        title: 'Situs Resmi Aplikasi',
                        value: projectWebsiteShort,
                        iconSize: 20,
                        onTap: () =>
                            openInBrowser(context, projectWebsiteUrl),
                      ),
                      SettingTile(
                        icon: Icons.person_outline_rounded,
                        title: 'Penulis',
                        value: projectAuthorName,
                        iconSize: 20,
                        onTap: () =>
                            openInBrowser(context, projectAuthorUrl),
                      ),
                      SettingTile(
                        icon: Icons.star_outline_rounded,
                        title: 'Beri Bintang untuk $projectRepoName',
                        value: 'GitHub',
                        showDivider: false,
                        iconSize: 20,
                        onTap: () => openInBrowser(context, projectRepoUrl),
                      ),
                    ],
                  ),
                  const SizedBox(height: 22),
                  AppPillButton(
                    icon: Icons.star_rounded,
                    label: 'Beri Bintang di GitHub untuk mendukung pembaruan berkelanjutan',
                    tone: AppButtonTone.gold,
                    expand: true,
                    onPressed: () => openInBrowser(context, projectRepoUrl),
                  ),
                  const SizedBox(height: 24),
                  Text(
                    'ApexDrama adalah klien drama pihak ketiga berbasis SDK open source:'
                    'Tidak resmi & tanpa login; data drama / favorit / riwayat / profil'
                    'semua tersimpan di perangkatmu, tanpa sistem akun backend.'
                    'Proyek ini open source di GitHub, kalau suka beri '
                    'beri Star di $projectRepoName!',
                    style: TextStyle(
                      fontSize: 12,
                      height: 1.7,
                      color: colors.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    'Disclaimer: proyek ini memakai API tidak resmi, hanya untuk belajar & riset,'
                    'Larang penggunaan komersial & pengambilan data masif. Hak cipta API dan konten'
                    'milik platform asli, risiko penggunaan ditanggung sendiri.',
                    style: TextStyle(
                      fontSize: 10.5,
                      height: 1.6,
                      color: colors.textTertiary,
                    ),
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

/// Kartu brand header: logo + nama + slogan + nomor versi.
class _BrandCard extends StatelessWidget {
  const _BrandCard({required this.version});

  final String version;

  @override
  Widget build(BuildContext context) {
    final AppColors colors = context.colors;
    return Column(
      children: <Widget>[
        // Logo versi transparan langsung ditempelkan di background halaman, tidak perlu kotak dan border.
        Image.asset(
          'assets/images/logo-transparent-sizes/logo-transparent-512.png',
          width: 104,
          height: 104,
          fit: BoxFit.contain,
        ),
        const SizedBox(height: 14),
        Text(
          'ApexDrama',
          style: TextStyle(
            fontSize: 21,
            height: 1.2,
            fontWeight: FontWeight.w800,
            color: colors.textPrimary,
          ),
        ),
        const SizedBox(height: 5),
        Text(
          projectSlogan,
          style: TextStyle(
            fontSize: 12,
            height: 1.2,
            color: colors.textSecondary,
          ),
        ),
        if (version.isNotEmpty) ...<Widget>[
          const SizedBox(height: 5),
          Text(
            'v$version',
            style: TextStyle(
              fontSize: 10.5,
              height: 1.2,
              color: colors.textTertiary,
            ),
          ),
        ],
      ],
    );
  }
}

class _InfoGroup extends StatelessWidget {
  const _InfoGroup({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final AppColors colors = context.colors;
    return Material(
      color: colors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: colors.hairline, width: 0.8),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(children: children),
    );
  }
}
