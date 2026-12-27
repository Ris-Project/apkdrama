import 'package:flutter_test/flutter_test.dart';
import 'package:apexduanju/app_state/update_channel_prefs.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    updateChannelNotifier.value = UpdateChannel.prerelease;
    updateChannelChosenNotifier.value = false;
  });

  test('Tanpa nilai tersimpan kanal default adalah prerelease', () async {
    updateChannelNotifier.value = UpdateChannel.stable;
    await loadUpdateChannel();
    expect(updateChannelNotifier.value, UpdateChannel.prerelease);
    expect(UpdateChannel.parse(null), UpdateChannel.prerelease);
  });

  test('saveUpdateChannel memperbarui notifier dan menyimpan', () async {
    await saveUpdateChannel(UpdateChannel.prerelease);
    expect(updateChannelNotifier.value, UpdateChannel.prerelease);
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('update.channel.v1'), 'prerelease');
  });

  test('Setelah restart loadUpdateChannel membaca balik nilai tersimpan', () async {
    await saveUpdateChannel(UpdateChannel.prerelease);
    // Simulasi restart: reset state memori sebelum memuat.
    SharedPreferences.setMockInitialValues(<String, Object>{
      'update.channel.v1': 'prerelease',
    });
    updateChannelNotifier.value = UpdateChannel.stable;
    await loadUpdateChannel();
    expect(updateChannelNotifier.value, UpdateChannel.prerelease);
  });

  test('Nilai ilegal tersimpan fallback ke prerelease default', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'update.channel.v1': 'bogus',
    });
    await loadUpdateChannel();
    expect(updateChannelNotifier.value, UpdateChannel.prerelease);
  });

  test('Setelah eksplisit memilih stable dan restart tetap stable, tidak tertimpa default baru', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'update.channel.v1': 'stable',
    });
    await loadUpdateChannel();
    expect(updateChannelNotifier.value, UpdateChannel.stable);
  });

  test('Tanpa nilai tersimpan chosen false, dengan nilai tersimpan legal true', () async {
    await loadUpdateChannel();
    expect(updateChannelChosenNotifier.value, isFalse);
    SharedPreferences.setMockInitialValues(<String, Object>{
      'update.channel.v1': 'bogus',
    });
    await loadUpdateChannel();
    expect(updateChannelChosenNotifier.value, isFalse);
    SharedPreferences.setMockInitialValues(<String, Object>{
      'update.channel.v1': 'stable',
    });
    await loadUpdateChannel();
    expect(updateChannelChosenNotifier.value, isTrue);
  });

  test('Setelah saveUpdateChannel chosen menjadi true', () async {
    await saveUpdateChannel(UpdateChannel.stable);
    expect(updateChannelChosenNotifier.value, isTrue);
  });

  test('Versi tertunda bisa disimpan dan dibaca, null saat belum tersimpan', () async {
    await loadUpdateChannel();
    expect(guidePostponedVersion, isNull);
    await saveGuidePostponedVersion('1.10.0');
    expect(guidePostponedVersion, '1.10.0');
    SharedPreferences.setMockInitialValues(<String, Object>{
      'update.channel.guidePostponed.v1': '1.10.0',
    });
    await loadUpdateChannel();
    expect(guidePostponedVersion, '1.10.0');
  });

  group('shouldShowUpdateChannelGuide', () {
    bool show({
      bool chosen = false,
      String? postponed,
      String current = '1.10.0',
    }) => shouldShowUpdateChannelGuide(
      channelChosen: chosen,
      postponedVersion: postponed,
      currentVersion: current,
    );

    test('Muncul bila belum pernah memilih dan belum pernah menunda', () {
      expect(show(), isTrue);
    });
    test('Sudah pernah memilih kanal eksplisit tidak dimunculkan', () {
      expect(show(chosen: true), isFalse);
    });
    test('Pernah ditunda di versi ini tidak dimunculkan', () {
      expect(show(postponed: '1.10.0'), isFalse);
    });
    test('Dimunculkan lagi bila versi sebelumnya pernah ditunda', () {
      expect(show(postponed: '1.9.2'), isTrue);
    });
    test('Versi saat ini kosong tidak dimunculkan', () {
      expect(show(current: ''), isFalse);
    });
  });
}
