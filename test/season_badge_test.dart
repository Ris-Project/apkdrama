import 'package:flutter_test/flutter_test.dart';

import 'package:apexduanju/utils/season_badge.dart';

void main() {
  group('seasonBadgeFromTitle', () {
    test('Mengenali nomor musim angka Tionghoa', () {
      expect(seasonBadgeFromTitle('天官赐福 第二季'), 'Musim 2');
      expect(seasonBadgeFromTitle('凡人修仙传第十二季'), 'Musim 12');
      expect(seasonBadgeFromTitle('仙逆 第十季'), 'Musim 10');
      expect(seasonBadgeFromTitle('剧名 第 3 季'), 'Musim 3');
      expect(seasonBadgeFromTitle('某剧【第4季】'), 'Musim 4');
      expect(seasonBadgeFromTitle('全角数字 第２季'), 'Musim 2');
    });

    test('Mengenali nomor musim angka Arab', () {
      expect(seasonBadgeFromTitle('某某 第2季'), 'Musim 2');
      expect(seasonBadgeFromTitle('某某 第21季'), 'Musim 21');
    });

    test('Mengenali nomor musim bahasa Inggris', () {
      expect(seasonBadgeFromTitle('Show Season 2'), 'Musim 2');
      expect(seasonBadgeFromTitle('show SEASON3'), 'Musim 3');
      expect(seasonBadgeFromTitle('Show 2nd Season'), 'Musim 2');
    });

    test('Mengenali S+angka (sebelumnya tidak boleh huruf)', () {
      expect(seasonBadgeFromTitle('漫剧S2'), 'Musim 2');
      expect(seasonBadgeFromTitle('漫剧 S12'), 'Musim 12');
    });

    test('Mengenali nomor musim di ekor tanpa kata "Musim ke-"', () {
      expect(seasonBadgeFromTitle('全球高考三季'), 'Musim 3');
      expect(seasonBadgeFromTitle('某剧四季'), 'Musim 4');
      expect(seasonBadgeFromTitle('某剧一季'), 'Musim 1');
      expect(seasonBadgeFromTitle('某剧 12季'), 'Musim 12');
      expect(seasonBadgeFromTitle('某剧十一季'), 'Musim 11');
    });

    test('Menghindari false alarm', () {
      expect(seasonBadgeFromTitle('KBS2 出品'), isNull); // logo stasiun bukan musim
      expect(seasonBadgeFromTitle('爱情公寓5'), isNull); // berakhir angka murni bukan musim
      expect(seasonBadgeFromTitle('这部剧全3季'), isNull); // jumlah total musim bukan nomor musim
      expect(seasonBadgeFromTitle('这部剧共十二季'), isNull); // jumlah total musim bukan nomor musim
      expect(seasonBadgeFromTitle('一年四季'), isNull); // idiom bukan nomor musim
      expect(seasonBadgeFromTitle('四季'), isNull); // nama utuhnya hanya "empat musim" tidak ditebak
      expect(seasonBadgeFromTitle('第2集精彩剧情'), isNull); // episode bukan musim
      expect(seasonBadgeFromTitle('三生三世十里桃花'), isNull); // kata angka di dalam judul drama
      expect(seasonBadgeFromTitle('第两百季'), isNull); // di luar rentang dukungan tidak menebak sembarangan
      expect(seasonBadgeFromTitle('普通剧名'), isNull);
    });

    test('Nomor musim keluar batas (0 atau lebih dari 99) tidak ditampilkan', () {
      expect(seasonBadgeFromTitle('第0季'), isNull);
    });
  });
}
