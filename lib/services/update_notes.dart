/// Perapian penjelasan untuk ditampilkan di popup pembaruan: hanya menyisakan teks, menghapus tautan, gambar dan segmen badge unduhan.
///
/// Penjelasan kanal stabil diambil dari isi Release (`UpdateService` membaca `body`), sedangkan isi dibuat
/// Saat dibuat CI akan ditambah satu segmen badge "Unduhan Multi-Platform" (`[![Android arm64](shields
/// gambar)](alamat aset)`); changelog otomatis juga membawa alamat PR dan
/// Baris `Full Changelog`. Ini berguna di halaman Release versi web, di popup dalam aplikasi hanya
/// Kebisingan: popup sendiri sudah punya tombol "Unduhan web / Unduhan langsung", dan `SimpleMarkdown`
/// Tidak mengenali sintaks gambar, akan menampilkan `![Android arm64](https://img.shields.io/...)` apa adanya
/// dipipihkan.
///
/// Hanya berlaku untuk tampilan, tidak mengubah kontrak data `UpdateInfo.notes` (cache dan troubleshooting tetap memakai teks asli).
class UpdateNotes {
  const UpdateNotes._();

  /// Judul awal bagian lencana; di dalam teks Release, selalu ditulis sebagai judel kedua.
  static final RegExp _downloadHeading = RegExp(r'^#{1,6}\s*多平台下载\s*$');

  /// Batas akhir paragraf: judul berikutnya di tingkat apa pun.
  static final RegExp _anyHeading = RegExp(r'^#{1,6}\s+\S');

  /// Gambar dalam baris `![alt](url)`; URL gambar tanpa tanda kurung, berhenti saat menemukan `)`.
  static final RegExp _image = RegExp(r'!\[[^\]]*\]\([^)]*\)');

  /// Tautan kosong yang tersisa setelah gambar dihapus `[](url)` (lencana adalah sisa bentuk tautan bersarang).
  static final RegExp _emptyLink = RegExp(r'\[\s*\]\([^)]*\)');

  /// Tautan normal `[teks](url)`: hanya menyisakan teks.
  static final RegExp _link = RegExp(r'\[([^\[\]]+)\]\([^)]*\)');

  /// Alamat menting (link PR/commit di changelog).
  static final RegExp _bareUrl = RegExp(r'<?https?://[^\s)>]+>?');

  /// Tanda tangan otomatis GitHub changelog: ` by @user in <alamat>`.
  static final RegExp _authorTail = RegExp(r'\s+by\s+@[\w-]+\s+in\s*$');

  /// Hanya menyisakan baris tag seperti `**Full Changelog:**:` (alamat telah dihapus), baris tersebut dibuang.
  static final RegExp _changelogLine =
      RegExp(r'^\**Full Changelog:?\**\s*:?\s*$');

  /// Kompresi baris kosong beruntun, dan menghapus spasi berlebih yang tersisa setelah menghapus gambar.
  static final RegExp _blankRun = RegExp(r'\n{3,}');
  static final RegExp _extraSpaces = RegExp(r'[ \t]{2,}');

  /// Judul otomatis GitHub (What's Changed) diterjemahkan ke Bahasa
  /// Indonesia supaya dialog update konsisten berbahasa Indonesia.
  static final RegExp _whatsChanged = RegExp(
    r"^\**\s*What'?s? Changed\s*:?\**\s*$",
    caseSensitive: false,
  );

  /// Peta judul bagian China → Indonesia untuk catatan rilis lama yang
  /// masih memakai heading Mandarin (rilis baru sudah ditulis langsung
  /// dalam Bahasa Indonesia di updates.json).
  static const Map<String, String> _zhHeadings = <String, String>{
    '本次更新': 'Pembaruan Ini',
    '新功能': 'Fitur Baru',
    '修复': 'Perbaikan',
    '说明': 'Catatan',
    '升级说明': 'Catatan Pembaruan',
    '界面调整': 'Penyesuaian Antarmuka',
    '体验改进': 'Perbaikan Pengalaman',
    '其他': 'Lainnya',
    '其他修复': 'Perbaikan Lainnya',
    '预发布版本': 'Versi Pra-rilis',
    '多平台下载': 'Unduhan Multi-Platform',
  };

  static String sanitize(String raw) {
    final List<String> lines = <String>[];
    for (final String line in _dropDownloadSection(raw).split('\n')) {
      final String text = _textOnly(line);
      if (_changelogLine.hasMatch(text.trim())) {
        continue;
      }
      lines.add(_translateHeading(text));
    }
    return lines.join('\n').replaceAll(_blankRun, '\n\n').trim();
  }

  /// Terjemahkan judul bagian ke Bahasa Indonesia:
  /// `## 本次更新` → `## Pembaruan Ini`, `What's Changed` → `Apa yang Berubah`.
  /// Baris tanpa `#` juga ditangani (GitHub kadang menulis judul tebal).
  static String _translateHeading(String line) {
    final String trimmed = line.trim();
    final RegExpMatch? heading =
        RegExp(r'^(#{1,6}\s+)(.+)$').firstMatch(trimmed);
    final String title = heading?.group(2) ?? trimmed;
    final String plain = title.replaceAll(RegExp(r'\**'), '').trim();
    if (_whatsChanged.hasMatch(plain)) {
      return line.replaceFirst(title, 'Apa yang Berubah');
    }
    final String? mapped = _zhHeadings[plain];
    if (heading == null || mapped == null) {
      return line;
    }
    return line.replaceFirst(title, mapped);
  }

  /// Hapus bagian 'Multi-platform Download': mulai dari judul hingga judul berikutnya di level apa pun.
  static String _dropDownloadSection(String raw) {
    final List<String> kept = <String>[];
    bool skipping = false;
    for (final String line in raw.split('\n')) {
      final String trimmed = line.trim();
      if (_downloadHeading.hasMatch(trimmed)) {
        skipping = true;
        continue;
      }
      if (skipping && !_anyHeading.hasMatch(trimmed)) {
        // Bar badge dan bar kosong di dalam segmen dibuang bersama.
        continue;
      }
      skipping = false;
      kept.add(line);
    }
    return kept.join('\n');
  }

  /// Baris tunggal hanya berisi teks: ambil gambar, biarkan teks untuk link, hapus alaman kosong dan tanda tangan di akhir.
  static String _textOnly(String line) {
    return line
        .replaceAll(_image, '')
        .replaceAll(_emptyLink, '')
        .replaceAllMapped(_link, (Match m) => m.group(1)!)
        .replaceAll(_bareUrl, '')
        .replaceFirst(_authorTail, '')
        .replaceAll(_extraSpaces, ' ')
        .trimRight();
  }
}
