import 'dart:io' show Platform;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../app_state/project_info.dart';
import '../services/diagnostic_log.dart';
import '../services/external_link.dart';
import '../services/net_diagnostics.dart';
import '../theme/app_colors.dart';
import '../widgets/ambient_glow.dart';
import '../widgets/page_header.dart';
import '../widgets/page_layout.dart';
import '../widgets/setting_tile.dart';
import '../widgets/settings_group.dart';

/// Membuka halaman masukan.
///
/// [fallbackReason] terisi (masuk lewat banner "Masukan" saat beranda fallback data demo),
/// Bagian atas halaman memberikan pintu masuk masukan sekali klik untuk kegagalan kali ini: log diagnostik dan probe jaringan otomatis ditempel ke
/// GitHub Issue yang sudah terisi, pengguna tak perlu lagi copy-paste manual.
void openFeedback(BuildContext context, {String? fallbackReason}) {
  Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (BuildContext _) =>
          FeedbackScreen(fallbackReason: fallbackReason),
    ),
  );
}

/// Halaman masukan: tanpa dependensi backend, mengumpulkan masukan lewat template terisi GitHub Issues dan log diagnostik yang dibersihkan.
class FeedbackScreen extends StatefulWidget {
  const FeedbackScreen({super.key, this.fallbackReason});

  /// Alasan fallback untuk demo data ini (dari fallback banner homepage); null untuk umpan balik biasa.
  final String? fallbackReason;

  @override
  State<FeedbackScreen> createState() => _FeedbackScreenState();
}

class _FeedbackScreenState extends State<FeedbackScreen> {
  String _versionLabel = 'Tidak diketahui';
  bool _copyingLog = false;
  bool _submittingFallback = false;

  @override
  void initState() {
    super.initState();
    _loadVersion();
  }

  Future<void> _loadVersion() async {
    try {
      final PackageInfo info = await PackageInfo.fromPlatform();
      if (!mounted) {
        return;
      }
      setState(() => _versionLabel = '${info.version}+${info.buildNumber}');
    } catch (_) {
      // Abaikan exception saat membaca versi, gunakan nilai default.
    }
  }

  String _envBlock() {
    return 'Versi aplikasi: $_versionLabel\n'
        'Platform: ${Platform.operatingSystem}\n'
        'Versi sistem: ${Platform.operatingSystemVersion}';
  }

  Future<void> _openIssue({
    required String label,
    required String titlePrefix,
    required String promptBody,
  }) async {
    final Uri uri = Uri.parse('$projectRepoUrl/issues/new').replace(
      queryParameters: <String, String>{
        'labels': label,
        'title': titlePrefix,
        'body': '$promptBody\n\n### Lingkungan\n```\n${_envBlock()}\n```\n',
      },
    );
    await openInBrowser(context, uri.toString());
  }

  /// Umpan balik satu klik saat demonstrasi data fallback: log diagnostik (tanpa data pribadi, hanya ambil bagian akhir URL kontrol untuk membatasi panjang).
  /// Diisi bersama hasil probe jaringan ke dalam GitHub Issue, setelah dibuka pengguna bisa langsung kirimkan.
  Future<void> _submitFallbackFeedback() async {
    if (_submittingFallback) return;
    setState(() => _submittingFallback = true);
    try {
      final String report = await DiagnosticLog.instance.buildReport(
        appVersion: _versionLabel,
        platform: Platform.operatingSystem,
        osVersion: Platform.operatingSystemVersion,
      );
      final String network = await summarizeNetwork();
      final String excerpt = report.length > 3000
          ? report.substring(report.length - 3000)
          : report;
      final String reason = widget.fallbackReason ?? 'Gagal mengambil data nyata';
      await _openIssue(
        label: 'bug',
        titlePrefix: '[Bug] Data nyata gagal diambil, beralih ke data demo ',
        promptBody:
            '### Deskripsi masalah\n'
            'Saat membuka beranda, data nyata gagal diambil dan otomatis beralih ke data demo.\n'
            'Penyebab gagal(pesan aplikasi): $reason\n\n'
            '### Langkah mereproduksi\n'
            '1. Buka beranda aplikasi\n'
            '2. Perhatikan banner"Data Demo" di bagian atas\n\n'
            '### Kondisi jaringan\n'
            '```\n$network\n```\n\n'
            '### Log diagnostik(tanpa data pribadi, cuplikan akhir)\n'
            '```\n$excerpt\n```\n',
      );
    } catch (_) {
      _snack('Gagal membuat laporan umpan balik, coba lagi nanti');
    } finally {
      if (mounted) {
        setState(() => _submittingFallback = false);
      }
    }
  }

  Future<void> _copyTemplate() async {
    final String template =
        '[Deskripsi masalah / saran]\n\n[Langkah mereproduksi(jika masalah)]\n1. \n2. \n\n[Lingkungan]\n${_envBlock()}';
    await Clipboard.setData(ClipboardData(text: template));
    _snack('Template umpan balik & info lingkungan sudah disalin');
  }

  Future<void> _copyDiagnostics() async {
    if (_copyingLog) {
      return;
    }
    setState(() => _copyingLog = true);
    try {
      final String report = await DiagnosticLog.instance.buildReport(
        appVersion: _versionLabel,
        platform: Platform.operatingSystem,
        osVersion: Platform.operatingSystemVersion,
      );
      await Clipboard.setData(ClipboardData(text: report));
      _snack('Log diagnostik tanpa data pribadi sudah disalin, bisa ditempel ke laporan');
    } catch (_) {
      _snack('Gagal mengekspor log, coba lagi nanti');
    } finally {
      if (mounted) {
        setState(() => _copyingLog = false);
      }
    }
  }

  void _snack(String message) {
    if (!mounted) {
      return;
    }
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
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
            const PageHeader(title: 'Umpan Balik'),
            Expanded(
              child: ListView(
                padding: EdgeInsets.fromLTRB(horizontal, 10, horizontal, 28),
                children: <Widget>[
                  if (widget.fallbackReason != null) ...<Widget>[
                    _FallbackFeedbackCard(
                      reason: widget.fallbackReason!,
                      submitting: _submittingFallback,
                      onSubmit: _submitFallbackFeedback,
                    ),
                    const SizedBox(height: 16),
                  ],
                  SettingsGroup(
                    children: <Widget>[
                      SettingTile(
                        icon: Icons.bug_report_outlined,
                        title: 'Laporkan masalah / gangguan pemutaran',
                        value: 'GitHub Issue',
                        onTap: () => _openIssue(
                          label: 'bug',
                          titlePrefix: '[Bug] ',
                          promptBody: '### Deskripsi masalah\n\n### Langkah mereproduksi\n1. \n2. \n',
                        ),
                      ),
                      SettingTile(
                        icon: Icons.lightbulb_outline_rounded,
                        title: 'Kirim saran fitur',
                        value: 'GitHub Issue',
                        onTap: () => _openIssue(
                          label: 'enhancement',
                          titlePrefix: '[Saran] ',
                          promptBody: '### Fitur yang diharapkan\n\n### Skenario pemakaian\n',
                        ),
                      ),
                      SettingTile(
                        icon: Icons.copy_all_rounded,
                        title: 'Salin info lingkungan & template umpan balik',
                        value: 'Tidak ada akun tersedia',
                        onTap: _copyTemplate,
                      ),
                      SettingTile(
                        icon: Icons.article_outlined,
                        title: 'Salin log diagnostik tanpa data pribadi',
                        value: _copyingLog ? 'Membuat…' : 'Untuk diagnosa gangguan',
                        showDivider: false,
                        onTap: _copyingLog ? null : _copyDiagnostics,
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  const _FaqCard(),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Kartu yang hanya terlihat saat masuk dari banner beranda karena fallback data demo: menjelaskan apa yang terjadi,
/// dan menyediakan pintu masuk masukan sekali klik lengkap dengan log diagnostik dan probe jaringan.
class _FallbackFeedbackCard extends StatelessWidget {
  const _FallbackFeedbackCard({
    required this.reason,
    required this.submitting,
    required this.onSubmit,
  });

  final String reason;
  final bool submitting;
  final VoidCallback onSubmit;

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
            'Data nyata gagal diambil, beralih ke data demo',
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w700,
              color: colors.textPrimary,
            ),
          ),
          const SizedBox(height: 10),
          Text(
            'Penyebab gagal: $reason\nHalaman ini menampilkan data demo offline, bukan konten nyata.'
            'Ketika melapor lewat tombol di bawah, log diagnostik tanpa data pribadi dan hasil probe jaringan(konektivitas DNS / HTTPS, '
            'ada tidaknya variabel lingkungan proxy), membantu memastikan masalah di jaringan, proxy, atau server.',
            style: TextStyle(
              fontSize: 12.5,
              height: 1.55,
              color: colors.textSecondary,
            ),
          ),
          const SizedBox(height: 12),
          FilledButton(
            onPressed: submitting ? null : onSubmit,
            child: Text(submitting ? 'Menyusun umpan balik…' : 'Laporkan masalah ini (GitHub Issue)'),
          ),
        ],
      ),
    );
  }
}

class _FaqCard extends StatelessWidget {
  const _FaqCard();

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
            'Saran penanganan umum',
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w700,
              color: colors.textPrimary,
            ),
          ),
          const SizedBox(height: 10),
          _item(colors, '1. Saat pemutaran patah-patah atau gagal memuat, coba ganti jaringan atau mulai ulang aplikasi, dan sertakan log diagnostik saat melapor.'),
          const SizedBox(height: 8),
          _item(colors, '2. Sebelum ganti perangkat atau pasang ulang, cadangkan favorit & progres di"Pengaturan → Sinkronisasi Cloud WebDAV".'),
          const SizedBox(height: 8),
          _item(colors, '3. Log diagnostik otomatis menghapus info pribadi, hanya menyimpan ringkasan peristiwa & lingkungan.'),
        ],
      ),
    );
  }

  Widget _item(AppColors colors, String text) {
    return Text(
      text,
      style: TextStyle(
        fontSize: 12.5,
        height: 1.55,
        color: colors.textSecondary,
      ),
    );
  }
}
