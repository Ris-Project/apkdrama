import 'package:apexduanju/app_state/boss_key_prefs.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  tearDown(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await loadBossKeyPrefs();
  });

  test('Tanpa save, boss key default aktif dengan auto pause saat tersembunyi', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    bossKeyEnabledNotifier.value = false;
    bossAutoStopNotifier.value = false;

    await loadBossKeyPrefs();

    expect(bossKeyEnabledNotifier.value, isTrue);
    expect(bossAutoStopNotifier.value, isTrue);
  });

  test('Setelah toggle tersimpan dan dimuat ulang tetap dipakai', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});

    await saveBossKeyEnabled(false);
    await saveBossAutoStop(false);
    bossKeyEnabledNotifier.value = true;
    bossAutoStopNotifier.value = true;
    await loadBossKeyPrefs();

    expect(bossKeyEnabledNotifier.value, isFalse);
    expect(bossAutoStopNotifier.value, isFalse);
  });

  test('Kombinasi default adalah Ctrl+Alt+B', () {
    expect(BossKeyCombo.defaultCombo.label, 'Ctrl+Alt+B');
    expect(BossKeyCombo.defaultCombo.activator.control, isTrue);
    expect(BossKeyCombo.defaultCombo.activator.alt, isTrue);
  });

  test('Kombinasi kustom setelah simpan dan muat ulang konsisten (label dan parameter yang dikirim)', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    const BossKeyCombo combo = BossKeyCombo(
      key: LogicalKeyboardKey.f5,
      control: true,
      shift: true,
    );

    await saveBossKeyCombo(combo);
    bossKeyComboNotifier.value = BossKeyCombo.defaultCombo;
    await loadBossKeyPrefs();

    expect(bossKeyComboNotifier.value, combo);
    expect(bossKeyComboNotifier.value.label, 'Ctrl+Shift+F5');
    expect(bossKeyComboNotifier.value.channelArguments['keyId'], 0x100000805);
  });

  test('Kombinasi tersimpan di luar rentang fallback ke default', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'bossKey.combo.v1': '${LogicalKeyboardKey.escape.keyId}|1|0|0|0',
    });

    await loadBossKeyPrefs();

    expect(bossKeyComboNotifier.value, BossKeyCombo.defaultCombo);
  });

  test('Sudah ada save, memuat menurut save', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'bossKey.enabled.v1': false,
      'bossKey.autoStop.v1': true,
    });

    await loadBossKeyPrefs();

    expect(bossKeyEnabledNotifier.value, isFalse);
    expect(bossAutoStopNotifier.value, isTrue);
  });
}
