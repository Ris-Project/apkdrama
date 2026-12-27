/// Kontrak repository data. UI hanya bergantung pada interface ini dan model domain App;
/// Ada tiga implementasi: SDK langsung / demo mock / (masa depan) backend HTTP buatan sendiri.
///
/// Repository layer bertanggung jawab: error diseragamkan menjadi [ApiException], cache hasil pemutaran, throttling panggilan sensitif.
library;

import '../../models/catalog.dart';
import '../../models/danmaku_cue.dart';
import '../../models/drama.dart';
import '../../models/playback.dart';
import '../../models/series_detail.dart';

/// Discovery / pencarian.
abstract class CatalogRepository {
  /// Halaman alur saluran beranda. [channelLabel] adalah nama saluran UI (rekomendasi/drama pendek/film...),
  /// Saluran tanpa pemetaan atau pemetaan gagal dilempar [UnsupportedError] oleh pemanggil untuk fallback.
  ///
  /// Pengambilan pertama halaman pertama mengirim [cursor] kosong; 'Ganti' mengambil [DramaPage.cursor] dari halaman sebelumnya
  /// Kembalikan apa adanya untuk mengambil batch berikutnya; [DramaPage.hasMore] menjadi false berarti sudah mencapai akhir.
  Future<DramaPage> discoverFeed(String channelLabel, {String cursor = ''});

  /// Halaman pencarian kata kunci. Halaman pertama kirimkan [cursor] kosong; [SearchPage.cursor] adalah kursor untuk halaman berikutnya,
  /// Ketika [SearchPage.hasMore] adalah false, berarti sudah mencapai akhir.
  Future<SearchPage> searchPage(
    String query, {
    String cursor = '',
    int pageSize = 20,
  });

  /// Kata saran pencarian.
  Future<List<String>> suggest(String prefix);

  /// Halaman beranda pencarian: "rekomendasi pencarian" + daftar pencarian populer.
  Future<SearchHome> searchHome();

  /// Halaman kategori: genre + episode.
  Future<List<Drama>> categorySeries(String categoryId);

  /// Ambil episode berdasarkan kondisi filter (shortFilter): [cursor] kosong ambil halaman pertama,
  /// Jika tidak, ambil halaman berikutnya (kontrak paginasi sama dengan antarmuka multi-halaman lainnya).
  Future<DramaPage> filter({
    Map<String, List<String>>? selections,
    String cursor = '',
  });

  /// Panel filter kategori (genre/status/pengurutan dll).
  ///
  /// [genre] adalah jenis scene (`short_play` / `comic_series` / `ai_series`,
  /// Kosong berarti default scene). ID opsi seperti tema/setting untuk scene berbeda sepenuhnya,
  /// Panel harus dimuat per scene, jika tidak, id scene lama akan digunakan sebagai nilai filter.
  Future<List<FilterGroupData>> filterPanel({String genre = ''});

  /// Agregasi halaman detail: data episode lengkap + multi-musim + rekomendasi terkait.
  Future<SeriesDetailData> seriesDetail(String seriesId);

  /// Kalender baru ([date] adalah YYYYMMDD, kosong berarti hari ini).
  Future<List<Drama>> newReleases({String? date});
}

/// papan peringkat.
abstract class RankRepository {
  /// Halaman papan peringkat: Tab (konten/papan peringkat) dan item. Tanpa parameter kembali ke papan peringkat default.
  Future<RankPage> rankPage({String? contentId, String? boardId});
}

/// Pembagian episode dan pemutaran.
abstract class PlaybackRepository {
  /// Daftar episode publik dari suatu drama pendek.
  Future<List<EpisodeInfo>> episodes(String seriesId);

  /// Mengurai model pemutaran satu episode (termasuk kunci konten).
  /// Perangkat anonim hanya bisa diparse sekali, hasilnya di-cache dan digunakan ulang berdasarkan episodeId.
  Future<PlaybackBundle> resolve(String episodeId);

  /// Parsing untuk pemutaran di latar depan: tambahkan lapisan pemulihan alamat di atas [resolve].
  ///
  /// When all parsing results fail to decode (typically full bytevc2, issue #8), retry parsing once;
  /// Jika masih stream buruk baru pertimbangkan ganti perangkat anonim. Pra-muat di latar belakang tetap memakai [resolve], tidak memakan jatah pemulihan.
  Future<PlaybackBundle> resolveForPlayback(String episodeId) =>
      resolve(episodeId);

  /// batalkan cache parsing untuk episode tertentu (saat gagal membuka stream), ambil alamat ulang saat [resolve] berikutnya.
  /// Tidak mempengaruhi cache episode lain. Saat semua tier bytevc2 tidak dapat didekode, ada kesempatan untuk parsing ulang
  /// Beralih ke stream yang dapat didekodekan (server mengganti encoding sesuai waktu parsing, issue #8).
  void invalidate(String episodeId);

  /// Danmaku satu episode, diurutkan berdasarkan waktu kemunculan. Pagination selesai di lapisan repositori;
  /// Jika pengambilan gagal, kembalikan daftar kosong (danmaku adalah tambahan, tidak boleh memengaruhi pemutaran).
  Future<List<DanmakuCue>> danmaku(String seriesId, String episodeId);
}

/// Satu halaman hasil pencarian: entri + cursor halaman berikutnya.
class SearchPage {
  const SearchPage({
    required this.items,
    required this.cursor,
    required this.hasMore,
  });

  final List<Drama> items;
  final String cursor;
  final bool hasMore;
}
