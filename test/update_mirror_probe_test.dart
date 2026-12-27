import 'package:apexduanju/services/update_mirror_probe.dart';
import 'package:apexduanju/services/update_mirrors.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('UpdateMirrorProbe.rank', () {
    test('Item sukses urut total waktu naik, item gagal di belakang', () {
      final List<String> order = UpdateMirrorProbe.rank(<MirrorProbeResult>[
        const MirrorProbeResult(
          id: UpdateMirrors.xgetId,
          ok: true,
          ttfb: Duration(milliseconds: 100),
          total: Duration(milliseconds: 1200),
        ),
        const MirrorProbeResult(
          id: UpdateMirrors.ghfastId,
          ok: true,
          ttfb: Duration(milliseconds: 300),
          total: Duration(milliseconds: 500),
        ),
        MirrorProbeResult.failed(UpdateMirrors.ghProxyId),
      ]);
      expect(order, <String>[
        UpdateMirrors.ghfastId,
        UpdateMirrors.xgetId,
        UpdateMirrors.ghProxyId,
      ]);
    });

    test('Total waktu sama diurutkan menurut latensi byte pertama', () {
      final List<String> order = UpdateMirrorProbe.rank(<MirrorProbeResult>[
        const MirrorProbeResult(
          id: UpdateMirrors.xgetId,
          ok: true,
          ttfb: Duration(milliseconds: 200),
          total: Duration(milliseconds: 500),
        ),
        const MirrorProbeResult(
          id: UpdateMirrors.ghfastId,
          ok: true,
          ttfb: Duration(milliseconds: 100),
          total: Duration(milliseconds: 500),
        ),
      ]);
      expect(order, <String>[UpdateMirrors.ghfastId, UpdateMirrors.xgetId]);
    });

    test('Semua gagal mempertahankan urutan default', () {
      final List<String> order = UpdateMirrorProbe.rank(<MirrorProbeResult>[
        MirrorProbeResult.failed(UpdateMirrors.ghProxyId),
        MirrorProbeResult.failed(UpdateMirrors.xgetId),
        MirrorProbeResult.failed(UpdateMirrors.ghfastId),
      ]);
      expect(order, UpdateMirrors.defaultOrder);
    });
  });

  group('UpdateMirrorProbe.preferredOrder', () {
    test('Membaca cache speedtest dan melengkapi mirror yang hilang', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'update.mirrorOrder': <String>[
          UpdateMirrors.ghProxyId,
          UpdateMirrors.ghfastId,
        ],
      });
      expect(await UpdateMirrorProbe.preferredOrder(), <String>[
        UpdateMirrors.ghProxyId,
        UpdateMirrors.ghfastId,
        UpdateMirrors.xgetId,
      ]);
    });

    test('Tanpa cache mengembalikan urutan default', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      expect(
        await UpdateMirrorProbe.preferredOrder(),
        UpdateMirrors.defaultOrder,
      );
    });
  });
}
