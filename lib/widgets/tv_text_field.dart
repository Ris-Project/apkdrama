import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app_state/tv_prefs.dart';
import '../services/device_profile.dart';

/// Text field yang bisa diisi normal di mode remote TV (perbaikan akar sama dengan issue #166).
///
/// Di TV fokus saja tidak memunculkan keyboard sistem, pemanggilan implisit Flutter juga sering tertahan,
/// Wajib memakai native SHOW_FORCED saat perubahan fokus / klik / sudah fokus lalu tekan tombol OK
/// (lihat penjelasan [showTvSystemKeyboard]). Di mode non-remote sama dengan
/// Persis seperti [TextField]. Parameter hanya meneruskan subset yang benar-benar dipakai proyek ini.
class TvTextField extends StatefulWidget {
  const TvTextField({
    super.key,
    required this.controller,
    this.autofocus = false,
    this.enabled = true,
    this.obscureText = false,
    this.keyboardType,
    this.maxLength,
    this.style,
    this.cursorColor,
    this.decoration,
    this.onTap,
    this.onChanged,
    this.onSubmitted,
  });

  final TextEditingController controller;
  final bool autofocus;
  final bool enabled;
  final bool obscureText;
  final TextInputType? keyboardType;
  final int? maxLength;
  final TextStyle? style;
  final Color? cursorColor;
  final InputDecoration? decoration;
  final VoidCallback? onTap;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;

  @override
  State<TvTextField> createState() => _TvTextFieldState();
}

class _TvTextFieldState extends State<TvTextField>
    with WidgetsBindingObserver {
  final FocusNode _focusNode = FocusNode(debugLabel: 'tvTextField');

  /// Apakah sistem input saat ini terbuka: saat terbuka, tombol enter dikendalikan oleh input, perubahan fokus tidak memicu ulang.
  bool _imeVisible = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _focusNode.addListener(_onFocusChange);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _focusNode.dispose();
    super.dispose();
  }

  void _onFocusChange() {
    if (!tvControlModeNotifier.value || !_focusNode.hasFocus || _imeVisible) {
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _focusNode.hasFocus) {
        unawaited(showTvSystemKeyboard());
      }
    });
  }

  /// Kotak input sudah fokus, tekan tombol 'OK' remote lagi: fokus tidak berubah, Tap tidak akan
  /// Teruskan kunci event ke luar untuk ditangkap. Izinkan jika keyboard sudah terbuka.
  KeyEventResult _handleConfirmKey(FocusNode node, KeyEvent event) {
    if (!tvControlModeNotifier.value || _imeVisible) {
      return KeyEventResult.ignored;
    }
    if (event is! KeyDownEvent) {
      return KeyEventResult.ignored;
    }
    final LogicalKeyboardKey key = event.logicalKey;
    if (key != LogicalKeyboardKey.select &&
        key != LogicalKeyboardKey.enter &&
        key != LogicalKeyboardKey.numpadEnter) {
      return KeyEventResult.ignored;
    }
    unawaited(showTvSystemKeyboard());
    return KeyEventResult.handled;
  }

  void _onTap() {
    widget.onTap?.call();
    if (tvControlModeNotifier.value) {
      unawaited(showTvSystemKeyboard());
    }
  }

  @override
  void didChangeMetrics() {
    super.didChangeMetrics();
    if (!mounted) {
      return;
    }
    final double keyboard = MediaQueryData.fromView(
      WidgetsBinding.instance.platformDispatcher.views.first,
    ).viewInsets.bottom / MediaQuery.of(context).devicePixelRatio;
    _imeVisible = keyboard > 0;
  }

  @override
  Widget build(BuildContext context) {
    // Focus luar hanya meneruskan tombol OK (menampilkan keyboard di TV), tidak meminta fokus sendiri.
    return Focus(
      canRequestFocus: false,
      onKeyEvent: _handleConfirmKey,
      child: TextField(
        controller: widget.controller,
        focusNode: _focusNode,
        autofocus: widget.autofocus,
        enabled: widget.enabled,
        obscureText: widget.obscureText,
        keyboardType: widget.keyboardType,
        maxLength: widget.maxLength,
        style: widget.style,
        cursorColor: widget.cursorColor,
        decoration: widget.decoration,
        onTap: _onTap,
        onChanged: widget.onChanged,
        onSubmitted: widget.onSubmitted,
      ),
    );
  }
}
