import 'package:apexduanju/services/update_notes.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('UpdateNotes.sanitize', () {
    test('Bentuk v1.9.1: mempertahankan isi dan changelog, membuang segmen badge dan alamat PR', () {
      const String raw = '## 本次更新\n'
          '\n'
          '- **修复 macOS / iOS 视频黑屏**：画面全黑；本版已恢复\n'
          '- 增加发布包校验\n'
          '\n'
          "## What's Changed\n"
          '* feat(update): Linux 接入应用内更新 by @Sxuan-Coder in '
          'https://github.com/Sxuan-Coder/open-apex-drama/pull/107\n'
          '\n'
          '## 多平台下载\n'
          '\n'
          '[![Android arm64](https://img.shields.io/badge/Android-3DDC84)](https://github.com/x/a.apk) '
          '[![Windows 安装器](https://img.shields.io/badge/Windows-0078D6)](https://github.com/x/s.exe)';

      final String notes = UpdateNotes.sanitize(raw);

      expect(notes.contains('多平台下载'), isFalse);
      expect(notes.contains('shields.io'), isFalse);
      expect(notes.contains('http'), isFalse);
      expect(notes.contains('@Sxuan-Coder'), isFalse);
      // Heading China otomatis diterjemahkan ke Bahasa Indonesia.
      expect(notes.contains('本次更新'), isFalse);
      expect(notes.contains('Pembaruan Ini'), isTrue);
      expect(notes.contains("What's Changed"), isFalse);
      expect(notes.contains('Apa yang Berubah'), isTrue);
      expect(notes.contains('修复 macOS / iOS 视频黑屏'), isTrue);
      expect(notes.contains('feat(update): Linux 接入应用内更新'), isTrue);
    });

    test('Judul dan konten se-level setelah segmen badge tidak tertelan', () {
      const String raw = '## 多平台下载\n'
          '\n'
          '[![Android](https://img.shields.io/badge/Android-3DDC84)](https://github.com/x/a.apk)\n'
          '\n'
          '## 附注\n'
          '\n'
          '- 支持覆盖安装';

      expect(UpdateNotes.sanitize(raw), '## 附注\n\n- 支持覆盖安装');
    });

    test('Tautan hanya menyisakan teks, gambar dihapus seluruh segmennya', () {
      final String notes = UpdateNotes.sanitize(
        '- Lihat [halaman rilis](https://github.com/x) untuk detail, screenshot ![preview](https://img/x.png) sudah siap',
      );
      expect(notes, '- Lihat halaman rilis untuk detail, screenshot sudah siap');
    });

    test('Alamat telanjang dan ekor signature dibersihkan, baris Full Changelog dibuang seluruhnya', () {
      const String raw = '* 修复 by @a-b_c in https://github.com/x/pull/1\n'
          '\n'
          '**Full Changelog**: https://github.com/x/commits/v1.9.1';

      expect(UpdateNotes.sanitize(raw), '* 修复');
    });

    test('Penjelasan teks murni: heading Tionghoa diterjemahkan, isi baris tetap', () {
      const String raw = '## 本次更新\n\n- **修复**：Putar\n- 优化选集';
      expect(
        UpdateNotes.sanitize(raw),
        '## Pembaruan Ini\n\n- **修复**：Putar\n- 优化选集',
      );
    });

    test('Isi kosong mengembalikan string kosong, fallback teks diserahkan ke pemanggil', () {
      expect(UpdateNotes.sanitize(''), '');
      expect(UpdateNotes.sanitize('  \n\n '), '');
      expect(
        UpdateNotes.sanitize('## 多平台下载\n\n[![a](https://img/x)](https://d)'),
        '',
      );
    });
  });
}
