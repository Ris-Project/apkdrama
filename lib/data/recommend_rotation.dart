/// Rotasi rekomendasi: hash string yang stabil menentukan mulai dari mana di pool kandidat,
/// membuat "hasil untuk drama yang sama stabil, drama berbeda melihat set yang berbeda".
library;

/// FNV-1a: hash string yang stabil antar proses.
///
/// `String.hashCode` tidak menjamin konsisten antar eksekusi, memakainya sebagai titik awal rotasi membuat drama yang sama
/// melihat rekomendasi yang benar-benar berbeda setelah start yang berbeda.
int stableHash(String value) {
  int hash = 0x811c9dc5;
  for (final int unit in value.codeUnits) {
    hash = ((hash ^ unit) * 0x01000193) & 0x7fffffff;
  }
  return hash;
}

/// Menjadikan hash [seed] sebagai titik awal, meng-unwrap [pool] secara melingkar (panjang tidak berubah).
List<T> rotateFrom<T>(List<T> pool, String seed) {
  if (pool.isEmpty) {
    return const <Never>[];
  }
  final int start = stableHash(seed) % pool.length;
  return <T>[
    for (int i = 0; i < pool.length; i++) pool[(start + i) % pool.length],
  ];
}

/// Mengatur ulang melingkar mulai dari entri setelah [lastIndex], untuk aliran kontinu "lanjut menggeser dari terakhir kali";
/// [lastIndex] negatif (belum ada titik ingatan) atau keluar batas (isinya sudah berganti) kembali ke [rotateFrom].
List<T> resumeFrom<T>(
  List<T> items, {
  required int lastIndex,
  required String fallbackSeed,
}) {
  if (items.length < 2) {
    return items;
  }
  if (lastIndex < 0 || lastIndex >= items.length) {
    return rotateFrom(items, fallbackSeed);
  }
  return <T>[
    ...items.sublist(lastIndex + 1),
    ...items.sublist(0, lastIndex + 1),
  ];
}
