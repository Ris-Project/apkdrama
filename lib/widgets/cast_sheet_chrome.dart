import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../theme/app_colors.dart';

/// Handle geser di bagian atas overlay screen casting (dipakai bersama pemilihan perangkat dan panel kontrol).
class CastSheetHandle extends StatelessWidget {
  const CastSheetHandle({super.key});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 10, bottom: 2),
      child: Container(
        width: 36,
        height: 4,
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.22),
          borderRadius: BorderRadius.circular(2),
        ),
      ),
    );
  }
}

/// Petunjuk berjalan di bawah overlay: iOS langsung putus stream saat ke background, platform lain cukup aplikasi masih berjalan.
String castKeepRunningHint() => defaultTargetPlatform == TargetPlatform.iOS
    ? 'Selama cast, jaga aplikasi tetap di depan dan jangan kunci layar: video didekripsi real-time di perangkat lalu dikirim ke TV.'
    : 'Video didekripsi di perangkat lalu dikirim ke TV; jaga aplikasi tetap berjalan selama autoplay & pencatatan progres.';

/// Gaya seragam untuk petunjuk di bagian bawah overlay.
class CastSheetHint extends StatelessWidget {
  const CastSheetHint(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 2, 18, 14),
      child: Text(
        text,
        style: const TextStyle(
          fontSize: 11.5,
          height: 1.5,
          color: AppTokens.immersiveTextTertiary,
        ),
      ),
    );
  }
}

const TextStyle castClockStyle = TextStyle(
  fontSize: 11.5,
  color: AppTokens.immersiveTextTertiary,
  fontFeatures: <FontFeature>[FontFeature.tabularFigures()],
);

String castClock(Duration value) {
  final int total = value.inSeconds < 0 ? 0 : value.inSeconds;
  final int hours = total ~/ 3600;
  final int minutes = (total % 3600) ~/ 60;
  final int seconds = total % 60;
  String two(int n) => n.toString().padLeft(2, '0');
  return hours > 0 ? '$hours:${two(minutes)}:${two(seconds)}' : '${two(minutes)}:${two(seconds)}';
}
