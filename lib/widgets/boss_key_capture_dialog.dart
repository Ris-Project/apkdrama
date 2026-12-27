import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app_state/boss_key_prefs.dart';

/// Membuka popup penangkap kombinasi boss key; mengembalikan kombinasi yang dipilih pengguna, batal mengembalikan null.
///
/// Tombol apa pun di dalam popup akan dicegat dan ditangkap: tombol modifier disusun dulu di preview, tombol utama jatuh
/// Hanya dalam rentang dukungan (huruf / angka / F1-F12) boleh dikonfirmasi; Esc batal.
Future<BossKeyCombo?> showBossKeyCaptureDialog(BuildContext context) {
  return showDialog<BossKeyCombo>(
    context: context,
    builder: (BuildContext context) => const _BossKeyCaptureDialog(),
  );
}

class _BossKeyCaptureDialog extends StatefulWidget {
  const _BossKeyCaptureDialog();

  @override
  State<_BossKeyCaptureDialog> createState() => _BossKeyCaptureDialogState();
}

class _BossKeyCaptureDialogState extends State<_BossKeyCaptureDialog> {
  BossKeyCombo? _captured;
  bool _unsupported = false;

  static final Set<LogicalKeyboardKey> _modifierKeys = <LogicalKeyboardKey>{
    LogicalKeyboardKey.control,
    LogicalKeyboardKey.controlLeft,
    LogicalKeyboardKey.controlRight,
    LogicalKeyboardKey.alt,
    LogicalKeyboardKey.altLeft,
    LogicalKeyboardKey.altRight,
    LogicalKeyboardKey.shift,
    LogicalKeyboardKey.shiftLeft,
    LogicalKeyboardKey.shiftRight,
    LogicalKeyboardKey.meta,
    LogicalKeyboardKey.metaLeft,
    LogicalKeyboardKey.metaRight,
  };

  BossKeyCombo _fromKeyboard(LogicalKeyboardKey key) {
    final HardwareKeyboard keyboard = HardwareKeyboard.instance;
    return BossKeyCombo(
      key: key,
      control: keyboard.isControlPressed,
      alt: keyboard.isAltPressed,
      shift: keyboard.isShiftPressed,
      meta: keyboard.isMetaPressed,
    );
  }

  String get _previewLabel {
    final BossKeyCombo? captured = _captured;
    if (captured != null) return captured.label;
    final HardwareKeyboard keyboard = HardwareKeyboard.instance;
    final List<String> parts = <String>[
      if (keyboard.isControlPressed) 'Ctrl',
      if (keyboard.isAltPressed) 'Alt',
      if (keyboard.isShiftPressed) 'Shift',
      if (keyboard.isMetaPressed) 'Win/⌘',
    ];
    return parts.isEmpty ? 'Tekan kombinasi tombol apa pun…' : '${parts.join('+')}+…';
  }

  KeyEventResult _handleKey(FocusNode node, KeyEvent event) {
    if (event.logicalKey == LogicalKeyboardKey.escape &&
        event is KeyDownEvent) {
      Navigator.of(context).pop();
      return KeyEventResult.handled;
    }
    if (event is KeyDownEvent) {
      if (_modifierKeys.contains(event.logicalKey)) {
        setState(() {});
        return KeyEventResult.handled;
      }
      if (isSupportedBossKey(event.logicalKey)) {
        setState(() {
          _captured = _fromKeyboard(event.logicalKey);
          _unsupported = false;
        });
      } else {
        setState(() => _unsupported = true);
      }
      return KeyEventResult.handled;
    }
    if (event is KeyUpEvent && _modifierKeys.contains(event.logicalKey)) {
      setState(() {});
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final BossKeyCombo current = bossKeyComboNotifier.value;
    return AlertDialog(
      title: const Text('Atur Kombinasi Tombol Boss'),
      content: Focus(
        autofocus: true,
        onKeyEvent: _handleKey,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(
              _previewLabel,
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 12),
            const Text('Tekan kombinasi yang kamu mau: mendukung huruf, angka & F1–F12, tombol modifier bisa Ctrl / Alt / Shift / Win(di macOS ⌘).'),
            if (_unsupported) ...<Widget>[
              const SizedBox(height: 8),
              const Text('Tombol ini tidak bisa jadi Tombol Boss, pakai huruf, angka, atau F1–F12.'),
            ],
            const SizedBox(height: 8),
            Text('Kombinasi saat ini: ${current.label}'),
          ],
        ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () =>
              Navigator.of(context).pop(BossKeyCombo.defaultCombo),
          child: const Text('Pulihkan Bawaan'),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Batal'),
        ),
        FilledButton(
          onPressed: _captured == null
              ? null
              : () => Navigator.of(context).pop(_captured),
          child: const Text('Pakai Kombinasi Ini'),
        ),
      ],
    );
  }
}
