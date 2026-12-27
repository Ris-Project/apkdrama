import 'dart:io';
import 'dart:typed_data';

/// Petunjuk keamanan transport alamat WebDAV.
///
/// Manifest membuka plaintext HTTP global demi WebDAV mandiri / LAN. Plaintext di LAN bisa
/// diterima; tapi saat alamat menunjuk host di luar LAN, akun sandi (Basic auth) dan data sinkronisasi akan
/// plaintext lewat jaringan. Alamat diisi pengguna sendiri, jadi hanya memberi peringatan, tidak memblokir.
///
/// Mengembalikan teks petunjuk; tanpa petunjuk mengembalikan null.
String? plaintextHttpWarning(String serverUrl) {
  final Uri? uri = Uri.tryParse(serverUrl.trim());
  if (uri == null ||
      !uri.isScheme('http') ||
      uri.host.isEmpty ||
      _isLocalHost(uri.host)) {
    return null;
  }
  return 'Saat ini HTTP polos dan server di luar LAN: akun, sandi, dan data sinkron tidak terenkripsi di jaringan, disarankan pakai https://';
}

/// Hostname satu segmen, domain lokal seperti `.local`, serta alamat privat / loopback / link-local.
bool _isLocalHost(String host) {
  // Literal IPv6 di Uri.host mengandung tanda kurung siku.
  final String bare = host.startsWith('[')
      ? host.substring(1, host.length - 1)
      : host;
  final InternetAddress? address = InternetAddress.tryParse(bare);
  if (address != null) {
    return _isLocalAddress(address);
  }
  final String name = bare.toLowerCase();
  if (!name.contains('.')) {
    return true;
  }
  return const <String>{
    '.local',
    '.lan',
    '.home',
    '.home.arpa',
    '.internal',
    '.localhost',
    '.localdomain',
  }.any((String suffix) => name.endsWith(suffix));
}

bool _isLocalAddress(InternetAddress address) {
  if (address.isLoopback || address.isLinkLocal) {
    return true;
  }
  final Uint8List bytes = address.rawAddress;
  if (address.type == InternetAddressType.IPv4) {
    // Alamat publik di luar 10/8, 172.16/12, 192.168/16 tidak dianggap lokal.
    return bytes[0] == 10 ||
        (bytes[0] == 172 && bytes[1] >= 16 && bytes[1] <= 31) ||
        (bytes[0] == 192 && bytes[1] == 168);
  }
  // IPv6: Alamat lokal unik fc00::/7.
  return (bytes[0] & 0xFE) == 0xFC;
}
