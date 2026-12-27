import 'package:apexduanju/providers/data_providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Platform data simulasi tidak boleh beralih ke SDK yang tidak tersedia', () {
    final container = ProviderContainer.test(
      overrides: [
        dataModeProvider.overrideWith(
          () => DataModeNotifier(sdkAvailable: false),
        ),
      ],
    );
    final notifier = container.read(dataModeProvider.notifier);

    expect(container.read(dataModeProvider), DataMode.mock);
    notifier.set(DataMode.sdk);
    expect(container.read(dataModeProvider), DataMode.mock);
    notifier.toggle();
    expect(container.read(dataModeProvider), DataMode.mock);
  });

  test('Saat SDK tersedia tetap bisa beralih balik dari data simulasi ke SDK', () {
    final container = ProviderContainer.test(
      overrides: [
        dataModeProvider.overrideWith(
          () => DataModeNotifier(initialMode: DataMode.mock),
        ),
      ],
    );

    expect(container.read(dataModeProvider), DataMode.mock);
    container.read(dataModeProvider.notifier).toggle();
    expect(container.read(dataModeProvider), DataMode.sdk);
  });
}
