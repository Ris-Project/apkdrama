import 'package:apexduanju/player/video_output.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  tearDown(() => debugDefaultTargetPlatformOverride = null);

  test('texture mengaktifkan akselerasi hardware di Darwin/Windows, Linux tetap nonaktif', () {
    for (final TargetPlatform platform in <TargetPlatform>[
      TargetPlatform.iOS,
      TargetPlatform.macOS,
      TargetPlatform.windows,
    ]) {
      debugDefaultTargetPlatformOverride = platform;
      expect(
        videoOutputConfiguration(
          VideoOutputMode.texture,
        ).enableHardwareAcceleration,
        true,
      );
    }
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    expect(
      videoOutputConfiguration(
        VideoOutputMode.texture,
      ).enableHardwareAcceleration,
      false,
    );
  });
}
