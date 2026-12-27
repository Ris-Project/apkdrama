/// Aturan penerimaan segmen path untuk direktori unduhan dan nama file.
///
/// ID berasal dari API remote dan langsung disambung ke path disk, jadi sebelum menulis ke disk wajib melewati sini:
/// - ID yang dikirim remote lewat gerbang paling ketat [isSafeId] / [requireSafeId];
/// - Nama hasil pemindaian disk (bisa diubah pengguna) hanya diblokir bila mengandung traversal, lihat [requireNoTraversal].
class DownloadIds {
  const DownloadIds._();

  /// ID yang dikirim oleh server hanya mengizinkan huruf, angka, `_`, dan `-`: Blokir terlebih dahulu pemisah jalur dan `..`,
  /// Penyimpanan tidak akan keluar dari direktori unduhan utama.
  static final RegExp _safeId = RegExp(r'^[A-Za-z0-9_-]{1,64}$');

  /// Nama perangkat yang dipertahankan di Windows: direktori yang dibentuk entah tidak dapat dibuat atau menunjuk ke perangkat.
  static final RegExp _reservedName = RegExp(
    r'^(con|prn|aux|nul|com[1-9]|lpt[1-9])$',
    caseSensitive: false,
  );

  /// [dramaId] / [episodeId] dapat digunakan sebagai direktori unduhan dan nama file.
  static bool isSafeId(String id) =>
      _safeId.hasMatch(id) && !_reservedName.hasMatch(id);

  /// Sama seperti [isSafeId], lempar [ArgumentError] jika tidak valid.
  static String requireSafeId(String id) {
    if (!isSafeId(id)) {
      throw ArgumentError.value(
        id,
        'id',
        'ID unduhan hanya boleh berisi huruf, angka, garis bawah, dan tanda hubung',
      );
    }
    return id;
  }

  /// Path segment tidak boleh memiliki pemisah, karakter kontrol, atau '.' / '..'. Lebih ketat dari [requireSafeId]
  /// Lebar: hapus ID yang didapat dari deteksi lokal berasal dari nama file di disk (pengguna mungkin mengubahnya),
  /// Cukup memastikan tidak melampaui batas.
  static String requireNoTraversal(String segment) {
    if (segment.isEmpty ||
        segment == '.' ||
        segment == '..' ||
        segment.contains(RegExp(r'[\\/\x00]'))) {
      throw ArgumentError.value(segment, 'id', 'Segmen path tidak valid');
    }
    return segment;
  }
}
