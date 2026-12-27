import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';

import '../app_state/project_info.dart';

/// Memanggil panel share sistem untuk membagikan drama.
///
/// Tanpa SDK platform pihak ketiga, didistribusikan ke aplikasi terinstal seperti QQ / WeChat lewat panel share sistem.
class DramaShare {
  const DramaShare._();

  /// Teks berbagi: nama drama + alamat unduhan repositori (selalu menunjuk ke halaman tempat Releases berada).
  static String message(String title) =>
      'Aku nonton drama"$title" di ApexDrama, rekomendasi buatmu!\n'
      'Alamat unduhan: $projectRepoUrl';

  /// Gagal tidak dilempar ke pemanggil, tetapi ditampilkan di [context], tidak mengganggu pemutaran.
  static Future<void> share(BuildContext context, String title) async {
    final bool ok = await _share(title);
    if (!ok && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Perangkat ini tidak bisa memanggil berbagi sistem')),
      );
    }
  }

  static Future<bool> _share(String title) async {
    try {
      await SharePlus.instance.share(ShareParams(text: message(title)));
      return true;
    } catch (_) {
      return false;
    }
  }
}
