import 'dart:math';

/// Membuat token acak dalam alamat forward: 32 digit heksadesimal, tiap screen casting diganti.
String castToken() {
  final Random random = Random.secure();
  final StringBuffer buffer = StringBuffer();
  for (int i = 0; i < 16; i++) {
    buffer.write(random.nextInt(256).toRadixString(16).padLeft(2, '0'));
  }
  return buffer.toString();
}

/// Path wajib `/cast/<token>.<ext>` (setelah token boleh ada suffix).
bool isCastPath(String path, String token) {
  if (!path.startsWith('/cast/')) {
    return false;
  }
  final String name = path.substring('/cast/'.length);
  final int dot = name.indexOf('.');
  return (dot < 0 ? name : name.substring(0, dot)) == token;
}
