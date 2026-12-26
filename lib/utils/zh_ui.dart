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

const Map<String, String> _zhLabels = <String, String>{
  '全部': 'Semua',
  '真人剧': 'Drama Nyata',
  '演员': 'Aktor',
  '电影': 'Film',
  '电视剧': 'Serial TV',
  '综艺': 'Variety',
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
  '都市': 'Urban',
  '古装': 'Kostum',
  '甜宠': 'Romantis',
  '悬疑': 'Misteri',
  '爱情': 'Cinta',
  '家庭': 'Keluarga',
  '穿越': 'Time Travel',
  '重生': 'Reinkarnasi',
  '逆袭': 'Comeback',
  '热血': 'Aksi',
  '动作': 'Aksi',
  '年代': 'Era',
  '喜剧': 'Komedi',
  '科幻': 'Sci-Fi',
  '奇幻': 'Fantasi',
  '现言': 'Roman Modern',
  '虐恋': 'Cinta Pahit',
  '闪婚': 'Menikah Kilat',
  '甜恋': 'Cinta Manis',
};
