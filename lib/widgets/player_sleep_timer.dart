import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../player/sleep_timer.dart';
import '../theme/app_colors.dart';
import 'player_sheet_header.dart';

/// Opsi yang tersedia di panel timer.
enum SleepTimerOption {
  off('Mati'),
  minutes15('15 mnt', Duration(minutes: 15)),
  minutes30('30 mnt', Duration(minutes: 30)),
  minutes60('60 mnt', Duration(minutes: 60)),
  minutes90('90 mnt', Duration(minutes: 90)),
  episodeEnd('Setelah Episode Ini');

  const SleepTimerOption(this.label, [this.duration = Duration.zero]);

  final String label;

  /// Durasi opsi countdown; [off] dan [episodeEnd] tidak menggunakan countdown, bernilai nol.
  final Duration duration;
}

/// Opsi yang harus di-highlight di panel: saat mati highlight "Tidak diaktifkan".
SleepTimerOption sleepTimerOptionFor(SleepTimerState? state) {
  if (state == null) {
    return SleepTimerOption.off;
  }
  if (state.mode == SleepTimerMode.episodeEnd) {
    return SleepTimerOption.episodeEnd;
  }
  for (final SleepTimerOption option in SleepTimerOption.values) {
    if (option.duration > Duration.zero && option.duration == state.total) {
      return option;
    }
  }
  return SleepTimerOption.off;
}

/// Teks di pintu masuk bar atas: saat mati hanya ikon (null), sisanya menampilkan countdown atau "putar sampai episode ini habis".
String? sleepTimerEntryLabel(SleepTimerState? state) {
  if (state == null) {
    return null;
  }
  if (state.mode == SleepTimerMode.episodeEnd) {
    return SleepTimerOption.episodeEnd.label;
  }
  return formatCountdown(state.remaining);
}

/// Teks countdown mm:ss (maksimal 90 menit, tanpa digit jam).
String formatCountdown(Duration remaining) {
  final int seconds = remaining.inSeconds;
  final String minutes = (seconds ~/ 60).toString().padLeft(2, '0');
  final String rest = (seconds % 60).toString().padLeft(2, '0');
  return '$minutes:$rest';
}

/// Petunjuk konfirmasi setelah terpilih.
String sleepTimerFeedback(SleepTimerOption option) {
  if (option == SleepTimerOption.episodeEnd) {
    return 'Mati otomatis setelah episode ini selesai';
  }
  if (option == SleepTimerOption.off) {
    return 'Timer mati otomatis dibatalkan';
  }
  return 'Akan mati otomatis dalam ${option.duration.inMinutes} menit';
}

/// Panel timer: grid opsi tiga kolom serupa panel kecepatan, setelah memilih pop kembali membawa [SleepTimerOption].
class SleepTimerSheet extends StatelessWidget {
  const SleepTimerSheet({super.key, required this.current});

  /// Status saat membuka panel, digunakan untuk menyoroti opsi saat ini.
  final SleepTimerState? current;

  @override
  Widget build(BuildContext context) {
    final SleepTimerOption selected = sleepTimerOptionFor(current);
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: _maxTextScale,
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            const PlayerSheetHeader(title: 'Timer Mati Otomatis', subtitle: 'Saat waktu habis, hentikan pemutaran dan keluar'),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 18),
              child: GridView.builder(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 3,
                  mainAxisSpacing: 10,
                  crossAxisSpacing: 10,
                  // Tinggi grid tetap: di mode lanskap panelnya lebar, tombol tidak akan membesar kotak besar.
                  mainAxisExtent: _cellHeight,
                ),
                itemCount: SleepTimerOption.values.length,
                itemBuilder: (BuildContext context, int index) {
                  final SleepTimerOption option =
                      SleepTimerOption.values[index];
                  return _SleepOptionCell(
                    label: option.label,
                    selected: option == selected,
                    onTap: () => Navigator.of(context).pop(option),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SleepOptionCell extends StatelessWidget {
  const _SleepOptionCell({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: selected
          ? AppTokens.immersiveAccent
          : Colors.white.withValues(alpha: 0.08),
      borderRadius: BorderRadius.circular(8),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6),
          child: Center(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                label,
                maxLines: 1,
                style: TextStyle(
                  fontSize: 13.5,
                  height: 1.1,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  color: selected
                      ? Colors.white
                      : Colors.white.withValues(alpha: 0.78),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Pintu masuk "Timer" di bar atas.
///
/// Saat mati berupa ikon selebar tombol ikon tetangga; saat timer berjalan menjadi kapsul warna aksen, menampilkan
/// Countdown (mm:ss) atau "putar sampai episode ini habis". Hanya membangun ulang dirinya, tidak menyeret seluruh halaman putar.
class SleepTimerEntry extends StatelessWidget {
  const SleepTimerEntry({super.key, required this.timer, required this.onTap});

  final ValueListenable<SleepTimerState?> timer;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<SleepTimerState?>(
      valueListenable: timer,
      builder: (BuildContext context, SleepTimerState? state, Widget? _) {
        final bool armed = state != null;
        final String? label = sleepTimerEntryLabel(state);
        return Tooltip(
          message: 'Timer Mati Otomatis',
          child: Semantics(
            button: true,
            // Saat tidak aktif, hanya ada satu ikon, software screen reader mengenali dari nama ini.
            label: 'Timer Mati Otomatis',
            child: MediaQuery.withClampedTextScaling(
              maxScaleFactor: _maxTextScale,
              child: Material(
                color: armed ? AppTokens.immersiveAccent : Colors.transparent,
                borderRadius: BorderRadius.circular(_entryHeight / 2),
                child: InkWell(
                  onTap: onTap,
                  borderRadius: BorderRadius.circular(_entryHeight / 2),
                  child: SizedBox(
                    height: _entryHeight,
                    child: Padding(
                      padding: EdgeInsets.symmetric(
                        horizontal: armed ? 10 : _idlePadding,
                      ),
                      // FittedBox: ruang header tidak cukup (layar sempit/ukuran font besar/bahasa lain) saat
                      // Seluruh kontainer kapsul diperkecil secara proporsional, ikon tidak akan pernah tumpah lagi.
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            Icon(
                              armed ? Icons.timer_rounded : Icons.timer_outlined,
                              size: 20,
                              color: Colors.white.withValues(alpha: 0.86),
                            ),
                            if (label != null) ...<Widget>[
                              const SizedBox(width: 4),
                              Text(
                                label,
                                maxLines: 1,
                                style: const TextStyle(
                                  fontSize: 12.5,
                                  height: 1.1,
                                  fontWeight: FontWeight.w700,
                                  color: Colors.white,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Teks di pintu masuk dan panel maksimal diperbesar 1.3 kali: mereka berdesakan di bar atas dan grid tiga kolom,
/// Di ukuran font sistem maksimal (2x) satu baris penuh akan overflow.
const double _maxTextScale = 1.3;

/// Tingginya sama dengan tombol ikon kotak lain di bar atas halaman putar, lebarnya sama saat tidak aktif (ikon 20 + margin kiri-kanan).
const double _entryHeight = 36;

/// Tinggi kotak opsi, konsisten dengan tinggi hasil rasio 2.4 semula di potret.
const double _cellHeight = 44;
const double _idlePadding = 8;
