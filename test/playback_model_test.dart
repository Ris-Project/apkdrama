import 'package:flutter_test/flutter_test.dart';
import 'package:apexduanju/models/playback.dart';

StreamInfo _stream(
  String definition,
  int height, {
  String codec = 'avc',
  bool protected = false,
}) =>
    StreamInfo(
      definition: definition,
      url: 'https://example.com/$definition',
      backupUrl: '',
      codec: codec,
      width: height * 16 ~/ 9,
      height: height,
      protected: protected,
    );

void main() {
  group('Pemilihan stream bytevc2 PlaybackBundle (issue #8)', () {
    test('Semua kualitas bytevc2 membuat allUndecodable true', () {
      final PlaybackBundle bundle = PlaybackBundle(
        episodeId: 'e1',
        streams: <StreamInfo>[
          _stream('360p', 360, codec: 'bytevc2'),
          _stream('1080p', 1080, codec: 'bytevc2'),
        ],
      );
      expect(bundle.allUndecodable, isTrue);
      expect(bundle.decodablePreferred, isNull);
    });

    test('Sebagian bytevc2: decodablePreferred hanya memilih resolusi tertinggi yang bisa didekode', () {
      final PlaybackBundle bundle = PlaybackBundle(
        episodeId: 'e1',
        streams: <StreamInfo>[
          _stream('360p', 360, codec: 'bytevc2'),
          _stream('720p', 720),
          _stream('1080p', 1080, codec: 'bytevc2'),
        ],
      );
      expect(bundle.allUndecodable, isFalse);
      final StreamInfo? picked = bundle.decodablePreferred;
      expect(picked, isNotNull);
      expect(picked!.definition, '720p');
    });

    test('preferred tetap mungkin memilih bytevc2 (fallback diberi tahu di layer pemutar)', () {
      final PlaybackBundle bundle = PlaybackBundle(
        episodeId: 'e1',
        streams: <StreamInfo>[
          _stream('720p', 720),
          _stream('1080p', 1080, codec: 'bytevc2'),
        ],
      );
      // preferred pilih resolusi tertinggi, tetap dapat bytevc2 1080p; 
      // Pemutar _pickStream lebih memilih decodablePreferred untuk menghindari masalah.
      expect(bundle.preferred!.definition, '1080p');
      expect(bundle.decodablePreferred!.definition, '720p');
    });

    test('Daftar stream kosong allUndecodable false (menghindari false alarm bundle kosong)', () {
      final PlaybackBundle bundle = PlaybackBundle(episodeId: 'e1', streams: const <StreamInfo>[]);
      expect(bundle.allUndecodable, isFalse);
    });

    test('isUndecodableCodec hanya mengenali bytevc2', () {
      expect(StreamInfo.isUndecodableCodec('bytevc2'), isTrue);
      expect(StreamInfo.isUndecodableCodec('h264'), isFalse);
      expect(StreamInfo.isUndecodableCodec(''), isFalse);
    });
  });
}
