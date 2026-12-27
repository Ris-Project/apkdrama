import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';

/// Client HTTP koneksi langsung LAN: eksplisit melewati proxy sistem / lingkungan.
///
/// Dokumen deskripsi TV dan alamat kontrol SOAP keduanya IP LAN. Di mesin berjalan software proxy
/// (lingkungan punya `http_proxy`) client default menyerahkan permintaan ke proxy, proxy tak menjangkau
/// LAN, tampaknya 502 atau timeout — terlihat seperti "TV tidak bisa tersambung", padahal permintaan tidak pernah keluar.
http.Client lanHttpClient({Duration timeout = const Duration(seconds: 4)}) {
  String direct(Uri _) => 'DIRECT';
  final HttpClient raw = HttpClient()
    ..findProxy = direct
    ..connectionTimeout = timeout;
  return IOClient(raw);
}
