import 'package:flutter/material.dart';

import '../services/translate/translate_service.dart';

/// Text dengan terjemahan otomatis ke Bahasa Indonesia untuk teks server
/// (judul drama, deskripsi, saran pencarian).
///
/// Aplikasi ini global Bahasa Indonesia: teks server yang masih China
/// TIDAK DITAMPILKAN apa adanya — disembunyikan dulu, lalu begitu hasil
/// terjemahan siap (biasanya <1 detik, buka berikutnya instan karena cache
/// disk di [TranslateService]) teks Indonesia muncul. Dengan ini tidak
/// ada lagi teks China yang terlihat di mana pun. Teks tanpa karakter
/// CJK tidak menyentuh jaringan sama sekali dan langsung tampil.
///
/// Sengaja tidak memakai Riverpod agar widget ini bisa dipump langsung di
/// widget test tanpa ProviderScope; dedupe & cache sudah ditangani
/// TranslateService.
class AutoTranslateText extends StatefulWidget {
  const AutoTranslateText(
    this.text, {
    super.key,
    this.style,
    this.maxLines,
    this.overflow,
    this.textAlign,
    this.semanticsLabel,
  });

  final String text;
  final TextStyle? style;
  final int? maxLines;
  final TextOverflow? overflow;
  final TextAlign? textAlign;
  final String? semanticsLabel;

  @override
  State<AutoTranslateText> createState() => _AutoTranslateTextState();
}

class _AutoTranslateTextState extends State<AutoTranslateText> {
  String? _translated;
  bool _requested = false;

  @override
  void initState() {
    super.initState();
    _requestTranslation();
  }

  @override
  void didUpdateWidget(AutoTranslateText oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.text != widget.text) {
      _translated = null;
      _requested = false;
      _requestTranslation();
    }
  }

  Future<void> _requestTranslation() async {
    if (_requested || !hasChinese(widget.text)) {
      return;
    }
    _requested = true;
    final String source = widget.text;
    try {
      final String result =
          await TranslateService.instance.translate(source);
      if (!mounted || result == source) {
        return;
      }
      setState(() => _translated = result);
    } catch (_) {
      // Terjemahan gagal: teks asli tetap tampil.
    }
  }

  /// Teks yang ditampilkan: hasil terjemahan bila siap; teks asli bila
  /// memang bukan CJK; string kosong bila terjemahan belum selesai —
  /// supaya tidak ada teks China yang pernah terlihat di UI.
  String get _display {
    final String? translated = _translated;
    if (translated != null && translated.isNotEmpty) {
      return translated;
    }
    if (hasChinese(widget.text)) {
      return '';
    }
    return widget.text;
  }

  @override
  Widget build(BuildContext context) {
    return Text(
      _display,
      style: widget.style,
      maxLines: widget.maxLines,
      overflow: widget.overflow,
      textAlign: widget.textAlign,
      semanticsLabel: widget.semanticsLabel,
    );
  }
}
