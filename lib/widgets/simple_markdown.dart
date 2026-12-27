import 'package:flutter/material.dart';

/// Renderer Markdown ringan untuk Release notes (cukup dipakai saja, tidak menarik library parse pihak ketiga).
///
/// Dukungan: judul `#`/`##`/`###`, daftar tak berurut `-`/`*`, daftar berurut `1.`,
/// `**bold**` inline dan `` `kode` ``, tautan `[teks](url)` hanya menampilkan teks.
/// Baris lainnya sebagai paragraf biasa.
class SimpleMarkdown extends StatelessWidget {
  const SimpleMarkdown(this.data, {super.key, this.baseStyle});

  final String data;
  final TextStyle? baseStyle;

  @override
  Widget build(BuildContext context) {
    final TextStyle fallback =
        baseStyle ?? const TextStyle(fontSize: 13, height: 1.55);
    final List<Widget> blocks = <Widget>[];
    for (final String rawLine in data.split('\n')) {
      final String line = rawLine.trimRight();
      if (line.trim().isEmpty) {
        blocks.add(const SizedBox(height: 8));
        continue;
      }
      final String trimmed = line.trim();
      // Judul: # / ## / ###
      final RegExpMatch? heading = RegExp(r'^(#{1,3})\s+(.*)$').firstMatch(
        trimmed,
      );
      if (heading != null) {
        final int level = heading.group(1)!.length;
        blocks.add(Padding(
          padding: const EdgeInsets.only(top: 4, bottom: 2),
          child: Text(
            _plain(heading.group(2)!),
            style: fallback.copyWith(
              fontSize: fallback.fontSize! + (4 - level),
              fontWeight: FontWeight.w700,
            ),
          ),
        ));
        continue;
      }
      // Daftar tidak berurutan
      final RegExpMatch? bullet = RegExp(r'^[-*•]\s+(.*)$').firstMatch(trimmed);
      if (bullet != null) {
        blocks.add(Padding(
          padding: const EdgeInsets.only(left: 6, bottom: 3),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.only(top: 7),
                child: Container(
                  width: 4,
                  height: 4,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: (fallback.color ?? Colors.grey).withValues(
                      alpha: 0.7,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text.rich(
                  _inline(bullet.group(1)!, fallback),
                ),
              ),
            ],
          ),
        ));
        continue;
      }
      // Daftar berurutan: pertahankan "1. " apa adanya sebagai paragraf (indentasi sejajar)
      final RegExpMatch? ordered = RegExp(r'^(\d+[.、)])\s+(.*)$').firstMatch(
        trimmed,
      );
      if (ordered != null) {
        blocks.add(Padding(
          padding: const EdgeInsets.only(left: 6, bottom: 3),
          child: Text.rich(
            TextSpan(
              children: <InlineSpan>[
                TextSpan(
                  text: '${ordered.group(1)} ',
                  style: fallback.copyWith(fontWeight: FontWeight.w600),
                ),
                ..._inline(ordered.group(2)!, fallback).children!,
              ],
            ),
          ),
        ));
        continue;
      }
      blocks.add(Padding(
        padding: const EdgeInsets.only(bottom: 3),
        child: Text.rich(_inline(trimmed, fallback)),
      ));
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: blocks,
    );
  }

  /// Hapus tanda md di dalam baris (digunakan untuk posisi teks murni seperti judul).
  static String _plain(String text) {
    return text
        .replaceAllMapped(RegExp(r'\*\*(.+?)\*\*'), (Match m) => m.group(1)!)
        .replaceAllMapped(RegExp(r'`(.+?)`'), (Match m) => m.group(1)!)
        .replaceAllMapped(
          RegExp(r'\[(.+?)\]\((.+?)\)'),
          (Match m) => m.group(1)!,
        );
  }

  /// Marker dalam baris → TextSpan: **bold**, `code`, [text](url) hanya menyisakan teks.
  static TextSpan _inline(String text, TextStyle base) {
    final List<InlineSpan> spans = <InlineSpan>[];
    final RegExp pattern = RegExp(
      r'\*\*(.+?)\*\*|`(.+?)`|\[(.+?)\]\((.+?)\)',
    );
    int cursor = 0;
    for (final RegExpMatch match in pattern.allMatches(text)) {
      if (match.start > cursor) {
        spans.add(TextSpan(text: text.substring(cursor, match.start)));
      }
      final String? bold = match.group(1);
      final String? code = match.group(2);
      final String? linkText = match.group(3);
      if (bold != null) {
        spans.add(
          TextSpan(
            text: bold,
            style: base.copyWith(fontWeight: FontWeight.w700),
          ),
        );
      } else if (code != null) {
        spans.add(
          TextSpan(
            text: code,
            style: base.copyWith(
              fontFamily: 'monospace',
              fontSize: (base.fontSize ?? 13) - 1,
              backgroundColor:
                  (base.color ?? Colors.grey).withValues(alpha: 0.10),
            ),
          ),
        );
      } else if (linkText != null) {
        spans.add(TextSpan(text: linkText));
      }
      cursor = match.end;
    }
    if (cursor < text.length) {
      spans.add(TextSpan(text: text.substring(cursor)));
    }
    return TextSpan(style: base, children: spans);
  }
}
