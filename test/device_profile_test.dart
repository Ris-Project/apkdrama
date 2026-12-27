import 'package:apexduanju/services/device_profile.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('preferredAndroidAbiToken', () {
    test('Saat mendukung arm64 prioritas arm64-v8a', () {
      expect(
        preferredAndroidAbiToken(<String>['arm64-v8a', 'armeabi-v7a']),
        'arm64-v8a',
      );
    });

    test('Hanya ABI 32-bit memilih armeabi-v7a', () {
      expect(
        preferredAndroidAbiToken(<String>['armeabi-v7a', 'armeabi']),
        'armeabi-v7a',
      );
    });

    test('Tanpa ABI yang didukung atau kosong mengembalikan null (pakai default lama)', () {
      expect(preferredAndroidAbiToken(<String>[]), isNull);
      expect(preferredAndroidAbiToken(<String>['x86_64', 'x86']), isNull);
    });
  });
}
