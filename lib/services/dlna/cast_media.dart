import '../../models/playback.dart';

/// Satu jalur stream yang diserahkan ke TV: TV menarik dari proxy mesin ini, proxy menarik ulang dari sumber.
class CastMedia {
  const CastMedia({
    required this.upstream,
    this.backupUpstream,
    this.contentKeyHex = '',
    this.duration = Duration.zero,
  });

  final Uri upstream;
  final Uri? backupUpstream;

  /// Durasi episode ini (dari hasil parsing); digunakan sebagai fallback untuk menentukan apakah 'selesai diputar'.
  final Duration duration;

  /// Kunci konten CENC (heksadesimal kecil) ; kosong untuk stream teks biasa.
  final String contentKeyHex;

  bool get encrypted => contentKeyHex.isNotEmpty;

  String get extension => 'mp4';

  String get mime => 'video/mp4';

}

/// Stream yang bisa diputar di TV: ada alamat, bisa didekode mesin ini, file tunggal, bukan stream tersegmentasi dengan trek audio terpisah.
///
/// Hanya mendukung MP4 file tunggal: playlist HLS harus menulis ulang alamat segmen, segmen juga harus lewat proxy mesin ini,
/// dan proxy mesin ini saat ini hanya meneruskan satu jalur byte stream, HLS plaintext dan HLS terenkripsi sama-sama tidak bisa di-cast.
/// Stream terenkripsi juga menuntut kunci sudah didapat dan berformat CENC.
StreamInfo? castableStream(StreamInfo stream, PlaybackBundle bundle) {
  if (stream.url.isEmpty || stream.undecodable || stream.dash || stream.hls) {
    return null;
  }
  if (!stream.protected) {
    return stream;
  }
  final bool cenc = stream.encryption.isEmpty || stream.encryption == 'cenc-aes-ctr';
  return cenc && bundle.hasKey ? stream : null;
}

/// Memilih satu jalur untuk screen casting: mengikuti kualitas yang dipilih pengguna, berikutnya urutan paling ramah TV —
/// plaintext diprioritaskan di atas terenkripsi, pada kualitas sama H.264 diprioritaskan di atas codec lain (TV lama sering hanya hard-decode
/// H.264), paling akhir baru bandingkan resolusi.
StreamInfo? pickCastStream(PlaybackBundle bundle, {String? preferred}) {
  final List<StreamInfo> candidates = <StreamInfo>[
    for (final StreamInfo s in bundle.streams)
      if (castableStream(s, bundle) != null) s,
  ];
  if (candidates.isEmpty) {
    return null;
  }
  if (preferred != null && preferred.isNotEmpty) {
    for (final StreamInfo s in candidates) {
      if (s.definition == preferred) {
        return s;
      }
    }
  }
  candidates.sort((StreamInfo a, StreamInfo b) {
    int rank(StreamInfo s) => s.protected ? 1 : 0;
    final int byProtection = rank(a).compareTo(rank(b));
    if (byProtection != 0) {
      return byProtection;
    }
    if (_h264(a) != _h264(b)) {
      return _h264(a) ? -1 : 1;
    }
    return b.height.compareTo(a.height);
  });
  return candidates.first;
}

bool _h264(StreamInfo s) =>
    s.codec == 'h264' || s.codec == 'avc' || s.codec == 'avc1';

/// Menyusun media casting dari hasil resolve; tidak ada stream yang bisa di-cast mengembalikan null.
CastMedia? castMediaFor(PlaybackBundle bundle, {String? preferred}) {
  final StreamInfo? stream = pickCastStream(bundle, preferred: preferred);
  if (stream == null) {
    return null;
  }
  final Uri? upstream = Uri.tryParse(stream.url);
  if (upstream == null) {
    return null;
  }
  final Uri? backup = stream.backupUrl.isEmpty ? null : Uri.tryParse(stream.backupUrl);
  return CastMedia(
    upstream: upstream,
    backupUpstream: backup,
    contentKeyHex: stream.protected ? bundle.contentKeyHex : '',
    duration: Duration(seconds: bundle.durationSeconds),
  );
}
