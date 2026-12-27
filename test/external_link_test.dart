import 'package:apexduanju/services/external_link.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('externalUri', () {
    test('http / https diloloskan apa adanya (scheme tidak sensitif huruf besar-kecil)', () {
      const String https = 'https://github.com/Sxuan-Coder/open-apex-drama';
      expect(externalUri(https), Uri.parse(https));
      const String http = 'HTTP://Example.com/a?b=1';
      expect(externalUri(http), Uri.parse(http));
    });

    test('File lokal, protokol kustom, protokol script sama sekali tidak dipanggil', () {
      expect(externalUri('file:///C:/Windows/System32/calc.exe'), isNull);
      expect(externalUri('ms-msdt:x'), isNull);
      expect(externalUri('search-ms:query=x'), isNull);
      expect(externalUri('javascript:alert(1)'), isNull);
      expect(externalUri('intent://scan/#Intent;scheme=zxing;end'), isNull);
    });

    test('Tautan ilegal dan alamat tanpa host dianggap tidak valid', () {
      expect(externalUri('not a url'), isNull);
      expect(externalUri('https:///no-host'), isNull);
      expect(externalUri(''), isNull);
    });
  });
}
