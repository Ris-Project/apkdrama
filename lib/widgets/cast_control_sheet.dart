import 'dart:async';

import 'package:flutter/material.dart';

import '../services/dlna/cast_controller.dart';
import '../theme/app_colors.dart';
import 'cast_sheet_chrome.dart';

/// Overlay kontrol saat screen casting: geser progres, episode sebelumnya / berikutnya, pause / lanjut, retry, akhiri.
Future<void> showCastControlSheet(
  BuildContext context,
  CastController controller, {
  required Future<void> Function() onStop,
  VoidCallback? onSwitchDevice,
}) {
  return showModalBottomSheet<void>(
    context: context,
    backgroundColor: Colors.transparent,
    isScrollControlled: true,
    builder: (BuildContext context) => _CastControlSheet(
      controller: controller,
      onStop: onStop,
      onSwitchDevice: onSwitchDevice,
    ),
  );
}

class _CastControlSheet extends StatefulWidget {
  const _CastControlSheet({
    required this.controller,
    required this.onStop,
    this.onSwitchDevice,
  });

  final CastController controller;
  final Future<void> Function() onStop;
  final VoidCallback? onSwitchDevice;

  @override
  State<_CastControlSheet> createState() => _CastControlSheetState();
}

class _CastControlSheetState extends State<_CastControlSheet> {
  double? _draggingSeconds;

  /// Akhiri / Ganti perangkat hanya merespons klik pertama: berhenti harus menunggu balasan perangkat, mungkin memakan waktu puluhan detik,
  /// Klik sekali lagi akan pop satu lapisan lagi, menutup halaman pemutaran juga.
  bool _leaving = false;

  String _phaseLabel(CastController c) => switch (c.phase) {
        CastPhase.connecting => 'Menyambung ke perangkat…',
        CastPhase.casting => c.playing ? 'Sedang diputar' : 'Dijeda',
        CastPhase.ended => 'Episode ini selesai',
        CastPhase.error => 'Cast bermasalah',
        CastPhase.idle => 'Terhenti',
      };

  /// Matikan panel lalu jalankan [action]: tombol masih bisa diklik saat animasi keluar panel berlangsung,
  /// Hizaiizinkan yang pertama saja.
  Future<void> _leave(Future<void> Function() action) async {
    if (_leaving) {
      return;
    }
    setState(() => _leaving = true);
    final NavigatorState nav = Navigator.of(context);
    nav.pop();
    await action();
  }

  @override
  Widget build(BuildContext context) {
    final CastController controller = widget.controller;
    return SafeArea(
      top: false,
      child: Container(
        decoration: const BoxDecoration(
          color: AppTokens.immersiveSurface,
          borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
        ),
        child: ListenableBuilder(
          listenable: controller,
          builder: (BuildContext context, _) {
            final double total = controller.duration.inSeconds.toDouble();
            final double max = total > 0 ? total : 1;
            final double shown =
                (_draggingSeconds ?? controller.position.inSeconds.toDouble())
                    .clamp(0, max);
            return Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                const CastSheetHandle(),
                _buildHeader(controller),
                if (controller.errorMessage.isNotEmpty)
                  _buildError(controller),
                _buildSlider(controller, shown, max, total),
                _buildTransport(controller),
                _buildFooterActions(context),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _buildHeader(CastController c) => Padding(
        padding: const EdgeInsets.fromLTRB(18, 6, 18, 4),
        child: Row(
          children: <Widget>[
            const Icon(Icons.cast_connected_rounded, color: Colors.white, size: 22),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    c.device?.name ?? 'Perangkat Cast',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      color: Colors.white,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '${c.title} · ${_phaseLabel(c)}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 12,
                      color: AppTokens.immersiveTextTertiary,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      );

  /// Pesan kesalahan; saat pemutaran gagal berulang saat mengambil sumber, tambahkan 'Muat ulang' (ambil ulang alamat dan lanjutkan pemutaran).
  Widget _buildError(CastController c) => Padding(
        padding: const EdgeInsets.fromLTRB(18, 6, 18, 0),
        child: Row(
          children: <Widget>[
            Expanded(
              child: Text(
                c.errorMessage,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 12,
                  height: 1.4,
                  color: AppTokens.immersiveAccentBright,
                ),
              ),
            ),
            if (c.canReload)
              TextButton(
                onPressed: () => unawaited(c.reload()),
                style: TextButton.styleFrom(
                  foregroundColor: Colors.white.withValues(alpha: 0.86),
                  textStyle: const TextStyle(fontSize: 12.5),
                ),
                child: const Text('Muat Ulang'),
              ),
          ],
        ),
      );

  Widget _buildSlider(
    CastController c,
    double shown,
    double max,
    double total,
  ) =>
      Padding(
        padding: const EdgeInsets.fromLTRB(14, 6, 14, 0),
        child: Column(
          children: <Widget>[
            Slider(
              value: shown,
              max: max,
              onChanged: c.canSeek
                  ? (double value) => setState(() => _draggingSeconds = value)
                  : null,
              onChangeEnd: (double value) {
                setState(() => _draggingSeconds = null);
                unawaited(c.seek(Duration(seconds: value.round())));
              },
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: <Widget>[
                  Text(
                    castClock(Duration(seconds: shown.round())),
                    style: castClockStyle,
                  ),
                  Text(
                    total > 0 ? castClock(Duration(seconds: total.round())) : '--:--',
                    style: castClockStyle,
                  ),
                ],
              ),
            ),
          ],
        ),
      );

  Widget _buildTransport(CastController c) => Padding(
        padding: const EdgeInsets.fromLTRB(18, 12, 18, 6),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: <Widget>[
            IconButton(
              tooltip: 'Episode Sebelumnya',
              onPressed: c.canPrevious ? () => unawaited(c.previous()) : null,
              icon: const Icon(Icons.skip_previous_rounded, size: 30),
              color: Colors.white,
              disabledColor: Colors.white.withValues(alpha: 0.25),
            ),
            const SizedBox(width: 20),
            if (c.phase == CastPhase.error)
              IconButton.filled(
                tooltip: 'Coba Lagi',
                onPressed: () => unawaited(c.retry()),
                icon: const Icon(Icons.refresh_rounded, size: 30),
              )
            else if (c.phase == CastPhase.connecting)
              const SizedBox(
                width: 48,
                height: 48,
                child: Padding(
                  padding: EdgeInsets.all(12),
                  child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                ),
              )
            else
              IconButton.filled(
                tooltip: c.playing ? 'Jeda' : 'Putar',
                onPressed: () =>
                    unawaited(c.playing ? c.pause() : c.resume()),
                icon: Icon(
                  c.playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                  size: 30,
                ),
              ),
            const SizedBox(width: 20),
            IconButton(
              tooltip: 'Episode Berikutnya',
              onPressed: c.canNext ? () => unawaited(c.next()) : null,
              icon: const Icon(Icons.skip_next_rounded, size: 30),
              color: Colors.white,
              disabledColor: Colors.white.withValues(alpha: 0.25),
            ),
          ],
        ),
      );

  Widget _buildFooterActions(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(18, 6, 18, 16),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: <Widget>[
            if (widget.onSwitchDevice != null) ...<Widget>[
              TextButton(
                onPressed: _leaving
                    ? null
                    : () => _leave(() async => widget.onSwitchDevice?.call()),
                style: TextButton.styleFrom(
                  foregroundColor: Colors.white.withValues(alpha: 0.78),
                ),
                child: const Text('Ganti Perangkat'),
              ),
              const SizedBox(width: 12),
            ],
            FilledButton.tonal(
              onPressed: _leaving ? null : () => _leave(widget.onStop),
              child: const Text('Akhiri Cast'),
            ),
          ],
        ),
      );
}
