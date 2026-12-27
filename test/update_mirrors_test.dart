import 'package:apexduanju/services/update_mirrors.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const String asset =
      'https://github.com/o/r/releases/download/v1.5.0/ApexDrama-v1.5.0-arm64-v8a.apk';

  group('UpdateMirrors.candidates', () {
    test('Urutan default: gh-proxy → xget → ghfast → tautan langsung resmi', () {
      expect(UpdateMirrors.candidates(asset), <String>[
        'https://gh-proxy.com/$asset',
        'https://xget.xi-xu.me/gh/o/r/releases/download/v1.5.0/ApexDrama-v1.5.0-arm64-v8a.apk',
        'https://ghfast.top/$asset',
        asset,
      ]);
    });

    test('Urutan speedtest diprioritaskan, mirror tak tercantum ditambahkan di ekor', () {
      expect(
        UpdateMirrors.candidates(asset, order: <String>['gh-proxy']),
        <String>[
          'https://gh-proxy.com/$asset',
          'https://xget.xi-xu.me/gh/o/r/releases/download/v1.5.0/ApexDrama-v1.5.0-arm64-v8a.apk',
          'https://ghfast.top/$asset',
          asset,
        ],
      );
    });

    test('Mirror id tidak dikenal diabaikan', () {
      final List<String> urls = UpdateMirrors.candidates(
        asset,
        order: <String>['unknown'],
      );
      expect(urls.first, startsWith('https://gh-proxy.com/'));
      expect(urls.last, asset);
    });

    test('Alamat non-GitHub tidak menghasilkan kandidat xget', () {
      const String direct = 'https://example.com/ApexDrama.apk';
      expect(UpdateMirrors.candidates(direct), <String>[
        'https://gh-proxy.com/$direct',
        'https://ghfast.top/$direct',
        direct,
      ]);
    });

    test('Hostname mirror diterka balik jadi mirror id, host tak dikenal mengembalikan null', () {
      expect(UpdateMirrors.idForHost('gh-proxy.com'), 'gh-proxy');
      expect(UpdateMirrors.idForHost('ghfast.top'), 'ghfast');
      expect(UpdateMirrors.idForHost('xget.xi-xu.me'), 'xget');
      expect(UpdateMirrors.idForHost('github.com'), isNull);
      expect(UpdateMirrors.idForHost('example.com'), isNull);
    });
  });
}
