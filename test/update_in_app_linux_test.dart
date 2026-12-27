import 'dart:io';

import 'package:apexduanju/services/update_in_app.dart';
import 'package:flutter_test/flutter_test.dart';

/// Konvensi path pembaruan dalam aplikasi Linux: aplikasi mencari script di `<direktori instalasi>/data/update.sh`,
/// Paket yang sudah diunduh dulu disalin ke `<direktori instalasi>/apexduanju.update.tar.gz` baru script me-rename-nya.
/// Salah menulis dua tempat ini tampaknya "diam-diam kembali ke unduhan web", makanya diawasi terpisah.
void main() {
  test('Script pembaruan dipatok di data/ direktori instalasi', () {
    final String path = UpdateInApp.linuxUpdateScriptPath('/opt/apexduanju');
    expect(
      path.split(Platform.pathSeparator).join('/'),
      '/opt/apexduanju/data/update.sh',
    );
  });

  test('Paket sementara ditaruh di direktori instalasi, satu filesystem dengan update.sh', () {
    final String path = UpdateInApp.linuxStagedTarballPath('/opt/apexduanju');
    expect(
      path.split(Platform.pathSeparator).join('/'),
      '/opt/apexduanju/apexduanju.update.tar.gz',
    );
  });
}
