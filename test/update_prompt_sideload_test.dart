import 'package:apexduanju/services/update_prompt.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('pickSideloadScheme', () {
    test('Keduanya terinstal prioritas SideStore (berjalan di perangkat, tanpa AltServer komputer)', () {
      expect(
        UpdatePrompt.pickSideloadSchemeForTest(
          sideStoreInstalled: true,
          altStoreInstalled: true,
        ),
        'sidestore',
      );
    });

    test('Hanya terinstal AltStore memakai AltStore', () {
      expect(
        UpdatePrompt.pickSideloadSchemeForTest(
          sideStoreInstalled: false,
          altStoreInstalled: true,
        ),
        'altstore',
      );
    });

    test('Tidak ada yang terinstal mengembalikan null (popup tidak memberi tombol ini)', () {
      expect(
        UpdatePrompt.pickSideloadSchemeForTest(
          sideStoreInstalled: false,
          altStoreInstalled: false,
        ),
        isNull,
      );
    });
  });

  group('buildSideloadInstallUrl', () {
    const String ipaUrl =
        'https://github.com/o/r/releases/download/v1.6.1/'
        'ApexDrama-1.6.1_ios_unsigned.ipa';

    test('Menyusun tautan sideload, alamat IPA di-encode utuh ke parameter url', () {
      expect(
        UpdatePrompt.buildSideloadInstallUrlForTest(
          scheme: 'sidestore',
          downloadUrl: ipaUrl,
        ),
        'sidestore://install?url=${Uri.encodeComponent(ipaUrl)}',
      );
    });

    test('Tanpa scheme mengembalikan null', () {
      expect(
        UpdatePrompt.buildSideloadInstallUrlForTest(
          scheme: null,
          downloadUrl: ipaUrl,
        ),
        isNull,
      );
    });

    test('Alamat unduhan bukan tautan langsung IPA (fallback ke halaman Release) mengembalikan null', () {
      expect(
        UpdatePrompt.buildSideloadInstallUrlForTest(
          scheme: 'sidestore',
          downloadUrl: 'https://github.com/o/r/releases/latest',
        ),
        isNull,
      );
    });
  });
}
