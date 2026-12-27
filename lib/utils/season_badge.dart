/// Mem-parse "musim ke berapa" dari judul drama, untuk badge pojok kiri atas sampul hasil pencarian.
///
/// Sengaja hanya mengenali penanda musim yang jelas, lebih baik kurang lapor daripada salah lapor:
/// - "Musim 2 / 第二季 / Musim 3" (termasuk angka fullwidth)
/// - "Season 2 / SEASON2" (tidak sensitif huruf besar-kecil)
/// - 「2nd Season / 3rd season」
/// - "S2" (menuntut sebelum S bukan huruf, mengecualikan logo stasiun seperti KBS2; setelah S tidak boleh langsung angka,
///   menghindari "S24" dianggap dua musim — memperlakukan S24 secara utuh sebagai penanda 24 musim sendiri juga mencurigakan,
///   jadi ekstra dibatasi nomor musim hasil parse tidak lebih dari 99)
/// - Berakhir angka murni (misal "Metropolitan 5") bukan penanda musim, tidak dicocokkan.
library;

final RegExp _cnSeason = RegExp(
  r'第\s*([0-9０-９一二两三四五六七八九十]+)\s*季',
);
final RegExp _enSeason = RegExp(
  r'Season\s*([0-9]+)',
  caseSensitive: false,
);
final RegExp _ordinalSeason = RegExp(
  r'([0-9]+)\s*(?:st|nd|rd|th)\s*Season',
  caseSensitive: false,
);

/// Sebelum S tidak boleh huruf (mengecualikan kode seperti KBS2 / HS2), setelah S tidak boleh langsung huruf atau angka
///(mengecualikan SC2, S2X dan sejenisnya). Memindai dengan String alih-alih satu regex, memudahkan menemukan titik awal kecocokan.
final RegExp _sSeason = RegExp(r'(?<![A-Za-z])S(\d{1,2})(?![0-9A-Za-z])');

/// Di ekor "tiga musim / empat musim / satu musim / 3 musim" (tanpa kata "Musim ke-"): hanya mengenali akhir judul drama,
/// Dan sebelum angka musim tidak boleh tahun/bulan/hari/hari/minggu (mengecualikan idiom seperti "empat musim setahun"),
/// Quan/gong (mengecualikan "total 3 musim"), juga tidak boleh angka atau angka Tionghoa
///(mengecualikan pencocokan salah seperti "dua musim" terpotong dari tengah "dua belas musim");
/// Judul drama yang hanya berisi kata "tiga musim" tidak dikenali, menghindari bertabrakan dengan drama pendek bernama sama.
final RegExp _tailSeason = RegExp(
  r'''(?<![年月日天周全共0-9０-９一二两三四五六七八九十])([0-9０-９]{1,2}|[一二两三四五六七八九十]{1,3})季\s*$''',
);

/// Mem-parse nomor musim dalam judul drama, tidak dikenali mengembalikan null.
int? seasonNumberFromTitle(String title) {
  final RegExpMatch? cn = _cnSeason.firstMatch(title);
  if (cn != null) {
    final int? number = _parseCnNumber(cn.group(1)!);
    if (number != null && number >= 1) {
      return number;
    }
  }
  final RegExpMatch? en = _enSeason.firstMatch(title);
  if (en != null) {
    return _clampSeason(int.tryParse(en.group(1)!));
  }
  final RegExpMatch? ordinal = _ordinalSeason.firstMatch(title);
  if (ordinal != null) {
    return _clampSeason(int.tryParse(ordinal.group(1)!));
  }
  final RegExpMatch? s = _sSeason.firstMatch(title);
  if (s != null) {
    return _clampSeason(int.tryParse(s.group(1)!));
  }
  final RegExpMatch? tail = _tailSeason.firstMatch(title);
  if (tail != null && tail.start > 0) {
    final int? number = _parseCnNumber(tail.group(1)!);
    return number == null ? null : _clampSeason(number);
  }
  return null;
}

/// Teks badge: mengenali nomor musim memberi "Musim N", jika tidak null (kartu tidak menampilkan badge ini).
String? seasonBadgeFromTitle(String title) {
  final int? number = seasonNumberFromTitle(title);
  return number == null ? null : 'Musim $number';
}

int? _clampSeason(int? value) {
  if (value == null || value < 1 || value > 99) {
    return null;
  }
  return value;
}

/// Angka Tionghoa (satu-dua ~ sembilan-puluh-semilan) ke angka Arab; kembalikan null bila tak dikenali.
int? _parseCnNumber(String raw) {
  // Ubah langsung angka full-width/semi-width.
  final String normalized = raw
      .replaceAll('０', '0')
      .replaceAll('１', '1')
      .replaceAll('２', '2')
      .replaceAll('３', '3')
      .replaceAll('４', '4')
      .replaceAll('５', '5')
      .replaceAll('６', '6')
      .replaceAll('７', '7')
      .replaceAll('８', '8')
      .replaceAll('９', '9');
  if (normalized.isNotEmpty && int.tryParse(normalized) != null) {
    return int.parse(normalized);
  }

  const Map<String, int> digits = <String, int>{
    '一': 1, '二': 2, '两': 2, '三': 3, '四': 4, '五': 5,
    '六': 6, '七': 7, '八': 8, '九': 9,
  };
  // Hanya mendukung 1~99, angka di atas (ratusan/ribuan) tidak dianggap sebagai nomor musim.
  if (raw.contains('百') || raw.contains('千') || raw.contains('零')) {
    return null;
  }
  final int tenIndex = raw.indexOf('十');
  if (tenIndex < 0) {
    return digits[raw];
  }
  if (raw.length == 1) {
    return 10; // "Musim Kesepuluh"
  }
  final int? tens = tenIndex == 0 ? 1 : digits[raw.substring(0, tenIndex)];
  final String rest = raw.substring(tenIndex + 1);
  final int? ones = rest.isEmpty ? 0 : digits[rest];
  if (tens == null || (rest.isNotEmpty && ones == null)) {
    return null;
  }
  return tens * 10 + (ones ?? 0);
}
