import 'package:flutter_test/flutter_test.dart';

import 'package:apexduanju/models/playback.dart';
import 'package:apexduanju/services/download/download_media.dart';

PlaybackBundle bundle(List<StreamInfo> streams, {String key = 'kkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkk'}) =>
    PlaybackBundle(episodeId: 'e1', streams: streams, contentKeyHex: key);

StreamInfo mp4({
  String definition = '720p',
  String codec = 'h264',
  int height = 720,
  bool protected = false,
  String encryption = '',
}) =>
    StreamInfo(
      definition: definition,
      url: 'https://cdn.example.com/a.mp4',
      backupUrl: '',
      codec: codec,
      height: height,
      protected: protected,
      encryption: encryption,
    );

void main() {
  test('Mengecualikan HLS / DASH / tanpa alamat / bytevc2', () {
    final PlaybackBundle b = bundle(<StreamInfo>[
      StreamInfo(
          definition: '720p',
          url: 'https://cdn.example.com/a.m3u8',
          backupUrl: '',
          hls: true),
      StreamInfo(
          definition: '720p',
          url: 'https://cdn.example.com/dash',
          backupUrl: '',
          dash: true),
      StreamInfo(definition: '720p', url: '', backupUrl: '', codec: 'h264'),
      StreamInfo(
          definition: '1080p',
          url: 'https://cdn.example.com/b.mp4',
          backupUrl: '',
          codec: 'bytevc2',
          height: 1080),
    ]);
    expect(pickDownloadStream(b), isNull);
  });

  test('Stream terenkripsi butuh kunci dan berformat cenc', () {
    final PlaybackBundle withKey = bundle(<StreamInfo>[
      mp4(protected: true, encryption: 'cenc-aes-ctr'),
    ]);
    expect(pickDownloadStream(withKey), isNotNull);

    final PlaybackBundle noKey =
        bundle(<StreamInfo>[mp4(protected: true)], key: '');
    expect(pickDownloadStream(noKey), isNull);

    final PlaybackBundle otherEnc = bundle(<StreamInfo>[
      mp4(protected: true, encryption: 'fairplay'),
    ]);
    expect(pickDownloadStream(otherEnc), isNull);
  });

  test('Kualitas sama H.264 diprioritaskan di atas codec lain, lalu resolusi tertinggi', () {
    final PlaybackBundle b = bundle(<StreamInfo>[
      mp4(codec: 'h265', height: 1080),
      mp4(codec: 'h264', height: 720),
      mp4(codec: 'h265', height: 480),
    ]);
    expect(pickDownloadStream(b)!.height, 720);
  });

  test('preferred mengenai kualitas yang ditentukan', () {
    final PlaybackBundle b = bundle(<StreamInfo>[
      mp4(definition: '480p', height: 480),
      mp4(definition: '1080p', height: 1080),
    ]);
    expect(pickDownloadStream(b, preferred: '480p')!.height, 480);
  });

  test('downloadMediaFor menghasilkan kunci dan alamat cadangan', () {
    final PlaybackBundle b = bundle(<StreamInfo>[
      mp4(protected: true, encryption: 'cenc-aes-ctr'),
    ]);
    final DownloadMedia? media = downloadMediaFor(b);
    expect(media, isNotNull);
    expect(media!.encrypted, isTrue);
    expect(media.upstream.host, 'cdn.example.com');

    final PlaybackBundle noCandidate = bundle(<StreamInfo>[]);
    expect(downloadMediaFor(noCandidate), isNull);
  });

  test('Sebab tidak didukung: HLS diberi tahu lebih dulu', () {
    final PlaybackBundle hls = bundle(<StreamInfo>[
      StreamInfo(
          definition: '720p',
          url: 'https://cdn.example.com/a.m3u8',
          backupUrl: '',
          hls: true),
    ]);
    expect(downloadUnsupportedReason(hls), contains('HLS'));

    final PlaybackBundle empty = bundle(<StreamInfo>[]);
    expect(downloadUnsupportedReason(empty), isNotNull);
  });
}
