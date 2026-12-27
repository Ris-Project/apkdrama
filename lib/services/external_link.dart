import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

/// Hanya http / https yang diserahkan ke sistem: `file:`, protokol kustom (`ms-settings:`
/// dan sejenisnya) di desktop langsung memanggil program lokal, tautan yang dikirim remote tidak boleh sampai ke langkah itu.
/// Tautan tidak valid atau tanpa host mengembalikan null.
Uri? externalUri(String url) {
  final Uri? uri = Uri.tryParse(url);
  if (uri == null ||
      uri.host.isEmpty ||
      !(uri.isScheme('http') || uri.isScheme('https'))) {
    return null;
  }
  return uri;
}

/// Membuka tautan eksternal dengan browser sistem; saat gagal (tanpa browser / tautan tidak valid) info ringan,
/// Tidak melempar pengecualian yang memutus UI pemanggil.
Future<void> openInBrowser(BuildContext context, String url) async {
  final Uri? uri = externalUri(url);
  if (uri == null) {
    _toast(context);
    return;
  }
  try {
    final bool launched = await launchUrl(
      uri,
      mode: LaunchMode.externalApplication,
    );
    if (!launched && context.mounted) {
      _toast(context);
    }
  } catch (_) {
    if (context.mounted) {
      _toast(context);
    }
  }
}

void _toast(BuildContext context) {
  ScaffoldMessenger.of(context).showSnackBar(
    const SnackBar(content: Text('Tidak bisa membuka browser, kunjungi tautan secara manual')),
  );
}
