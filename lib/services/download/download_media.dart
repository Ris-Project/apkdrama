import '../../models/playback.dart';

/// Stream yang dipilih satu tugas unduhan: set kriteria "MP4 file tunggal" yang sama dengan screen casting.
class DownloadMedia {
  const DownloadMedia({
    required this.upstream,
    this.backupUpstream,
    required this.contentKeyHex,
    required this.definition,
  });

  final Uri upstream;
  final Uri? backupUpstream;

  /// Kunci konten CENC (heksadesimal kecil) ; kosong untuk stream teks biasa.
  final String contentKeyHex;

  /// Label resolusi, disimpan di meta.json.
  final String definition;

  bool get encrypted => contentKeyHex.isNotEmpty;
}

/// Bisa diunduh atau tidak stream ini: kriteria sama dengan [castableStream] — hanya mendukung MP4 file tunggal,
/// HLS / DASH tersegmentasi / tanpa alamat / tidak bisa didekode (bytevc2) semuanya dikecualikan;
/// Stream terenkripsi juga menuntut kunci didapat dan berformat CENC.
StreamInfo? downloadableStream(StreamInfo stream, PlaybackBundle bundle) {
  if (stream.url.isEmpty || stream.undecodable || stream.dash || stream.hls) {
    return null;
  }
  if (!stream.protected) {
    return stream;
  }
  final bool cenc =
      stream.encryption.isEmpty || stream.encryption == 'cenc-aes-ctr';
  return cenc && bundle.hasKey ? stream : null;
}

/// Memilih satu jalur stream untuk unduhan. Hasil unduhan akan didekripsi menjadi plaintext, jadi "plaintext diprioritaskan"
/// Tidak bermakna bagi kualitas akhir: langsung H.264 kualitas sama diprioritaskan, resolusi tertinggi,
/// menghindari tingkat kualitas tinggi terenkripsi kualitas sama terlewat.
StreamInfo? pickDownloadStream(PlaybackBundle bundle, {String? preferred}) {
  final List<StreamInfo> candidates = <StreamInfo>[
    for (final StreamInfo s in bundle.streams)
      if (downloadableStream(s, bundle) != null) s,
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
    if (_h264(a) != _h264(b)) {
      return _h264(a) ? -1 : 1;
    }
    return b.height.compareTo(a.height);
  });
  return candidates.first;
}

bool _h264(StreamInfo s) =>
    s.codec == 'h264' || s.codec == 'avc' || s.codec == 'avc1';

/// Menyusun media unduhan dari hasil resolve; tidak ada stream yang bisa diunduh mengembalikan null.
DownloadMedia? downloadMediaFor(PlaybackBundle bundle, {String? preferred}) {
  final StreamInfo? stream = pickDownloadStream(bundle, preferred: preferred);
  if (stream == null) {
    return null;
  }
  final Uri? upstream = Uri.tryParse(stream.url);
  if (upstream == null) {
    return null;
  }
  final Uri? backup =
      stream.backupUrl.isEmpty ? null : Uri.tryParse(stream.backupUrl);
  return DownloadMedia(
    upstream: upstream,
    backupUpstream: backup,
    contentKeyHex: stream.protected ? bundle.contentKeyHex : '',
    definition: stream.definition,
  );
}

/// Sebab yang terbaca pengguna bahwa hasil resolve ini tidak punya stream yang bisa diunduh.
String downloadUnsupportedReason(PlaybackBundle bundle) {
  final bool hlsOnly = bundle.streams.isNotEmpty &&
      bundle.streams.every((StreamInfo s) => s.hls || s.dash);
  return hlsOnly
      ? 'Episode ini stream HLS / tersegmentasi, belum mendukung unduhan'
      : 'Episode ini belum punya kualitas yang bisa diunduh';
}
