import 'package:apexduanju/data/mappers.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('publishBadge', () {
    test('Waktu ISO dikonversi ke MM-DD', () {
      expect(
        publishBadge('2026-11-10T16:04:04'),
        '11-10',
      );
    });

    test('String kosong mengembalikan null (badge tidak ditampilkan)', () {
      expect(publishBadge(''), isNull);
    });

    test('Tidak bisa di-parse dikembalikan apa adanya', () {
      expect(publishBadge('Tidak diketahui'), 'Tidak diketahui');
    });
  });
}
