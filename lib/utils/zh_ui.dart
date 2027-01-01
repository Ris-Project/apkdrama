// Pemetaan label data yang berasal dari server (teks China) ke tampilan
// Bahasa Indonesia. Hanya dipakai saat MENAMPILKAN teks; nilai data asli
// tetap dipakai untuk logika/perbandingan sehingga tidak merusak request.
String zhUi(String? raw) {
  final String value = (raw ?? '').trim();
  if (value.isEmpty) {
    return value;
  }
  return _zhLabels[value] ?? value;
}

/// Konversi angka dalam label China (campuran Arab / lebar penuh / angka
/// China) menjadi integer. Mengembalikan null bila tidak bisa diparse.
/// Mendukung bentuk majemuk: 十一=11, 二十=20, 二十二=22.
int? _parseZhNumber(String raw) {
  final int? arabic = int.tryParse(raw);
  if (arabic != null) {
    return arabic;
  }
  const Map<String, int> digits = <String, int>{
    '一': 1, '二': 2, '两': 2, '三': 3, '四': 4,
    '五': 5, '六': 6, '七': 7, '八': 8, '九': 9,
  };
  const Map<String, int> units = <String, int>{'十': 10, '百': 100};
  int total = 0;
  int current = 0;
  bool any = false;
  for (final int code in raw.runes) {
    final String ch = String.fromCharCode(code);
    // Angka Arab lebar penuh ０-９ dipipihkan ke ASCII.
    final bool isFullwidth = code >= 0xFF10 && code <= 0xFF19;
    final int? digit = isFullwidth
        ? code - 0xFF10
        : digits[ch];
    if (digit != null) {
      current = current * 10 + digit;
      any = true;
    } else if (units[ch] != null) {
      total += (current == 0 ? 1 : current) * units[ch]!;
      current = 0;
      any = true;
    } else {
      return null;
    }
  }
  return any ? total + current : null;
}

/// Konversi label episode / musim dari server tanpa jaringan:
/// `第01集` → `Episode 01`, `第2季` → `Musim 2`, `第二十二集` → `Episode 22`.
/// Pola lain tetap apa adanya (judul bebas seperti `预告` diterjemahkan
/// lewat layanan terjemahan).
String episodeUi(String? raw) {
  final String value = (raw ?? '').trim();
  if (!value.contains('第')) {
    return value;
  }
  final String step1 = _replaceZhLabel(
    value,
    RegExp(r'第\s*([0-9０-９一二两三四五六七八九十百]+)\s*(集|话|期)'),
    'Episode',
  );
  return _replaceZhLabel(
    step1,
    RegExp(r'第\s*([0-9０-９一二两三四五六七八九十百]+)\s*季'),
    'Musim',
  );
}

/// Ganti semua pola [pattern] pada [input] dengan `[prefix] [angka]`.
/// Angka Arab (termasuk lebar penuh) dipertahankan apa adanya supaya
/// `第01集` tetap `Episode 01` (nol di depan tidak hilang); angka China
/// dikonversi ke Arab; pola yang gagal diparse dibiarkan apa adanya.
String _replaceZhLabel(String input, RegExp pattern, String prefix) {
  return input.replaceAllMapped(pattern, (Match m) {
    final String rawNumber = m.group(1)!;
    final bool allDigits = rawNumber.runes.every(
      (int code) =>
          (code >= 0x30 && code <= 0x39) || (code >= 0xFF10 && code <= 0xFF19),
    );
    if (allDigits) {
      final String ascii = String.fromCharCodes(<int>[
        for (final int code in rawNumber.runes)
          code >= 0xFF10 && code <= 0xFF19 ? code - 0xFF10 + 0x30 : code,
      ]);
      return '$prefix $ascii';
    }
    final int? number = _parseZhNumber(rawNumber);
    return number == null ? m.group(0)! : '$prefix $number';
  });
}

const Map<String, String> _zhLabels = <String, String>{
  '全部': 'Semua',
  '真人剧': 'Drama Nyata',
  '演员': 'Aktor',
  '电影': 'Film',
  '电视剧': 'Serial Televisi',
  '综艺': 'Hiburan',
  '动漫': 'Anime',
  '短剧': 'Drama',
  '漫剧': 'Drama Animasi',
  '推荐': 'Rekomendasi',
  '热播榜': 'Peringkat Terpopuler',
  '新剧榜': 'Peringkat Drama Baru',
  '完结榜': 'Peringkat Tamat',
  '推荐榜': 'Peringkat Rekomendasi',
  '题材': 'Genre',
  '地区': 'Wilayah',
  '年份': 'Tahun',
  '排序': 'Urutkan',
  '更多好剧': 'Drama Lainnya',
  '更多漫剧': 'Lainnya · Drama Animasi',
  '更多电影': 'Lainnya · Film',
  '更多电视剧': 'Lainnya · Serial TV',
  '更多真人剧': 'Lainnya · Drama Nyata',
  '相关推荐': 'Rekomendasi Terkait',
  '免费': 'Gratis',
  '付费': 'Berbayar',
  '最新': 'Terbaru',
  '最热': 'Terpopuler',
  '都市': 'Perkotaan',
  '古装': 'Kostum',
  '甜宠': 'Romantis',
  '悬疑': 'Misteri',
  '爱情': 'Cinta',
  '家庭': 'Keluarga',
  '穿越': 'Perjalanan Waktu',
  '重生': 'Reinkarnasi',
  '逆袭': 'Kebangkitan',
  '热血': 'Aksi',
  '动作': 'Aksi',
  '年代': 'Era',
  '喜剧': 'Komedi',
  '科幻': 'Fiksi Ilmiah',
  '奇幻': 'Fantasi',
  '现言': 'Roman Modern',
  '虐恋': 'Cinta Pahit',
  '闪婚': 'Menikah Kilat',
  '甜恋': 'Cinta Manis',
};
