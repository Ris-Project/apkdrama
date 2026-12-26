/// 更新弹窗展示用的说明整理：只留文字，去掉链接、图片与下载徽章段。
///
/// 稳定通道的说明取自 Release 正文（`UpdateService` 读 `body`），而正文由
/// CI 生成时会被追加一段「多平台下载」徽章（`[![Android arm64](shields
/// 图链)](资产地址)` 的嵌套链接）；自动 changelog 还会带 PR 地址与
/// `Full Changelog` 行。这些在网页版 Release 页里有用，在应用内弹窗里只是
/// 噪音：弹窗自己就有「网页下载 / 直连下载」按钮，而且 `SimpleMarkdown`
/// 不认图片语法，会把 `![Android arm64](https://img.shields.io/...)` 原样
/// 铺出来。
///
/// 只作用于展示，不改 `UpdateInfo.notes` 的数据契约（缓存与排障仍拿原文）。
class UpdateNotes {
  const UpdateNotes._();

  /// 徽章段起始标题；Release 正文里固定写成二级标题。
  static final RegExp _downloadHeading = RegExp(r'^#{1,6}\s*多平台下载\s*$');

  /// 段落的结束边界：下一个任何级别的标题。
  static final RegExp _anyHeading = RegExp(r'^#{1,6}\s+\S');

  /// 行内图片 `![alt](url)`；图链里不带括号，遇到 `)` 即结束。
  static final RegExp _image = RegExp(r'!\[[^\]]*\]\([^)]*\)');

  /// 图片被摘掉后剩下的空链接 `[](url)`（徽章是嵌套链接的残留形态）。
  static final RegExp _emptyLink = RegExp(r'\[\s*\]\([^)]*\)');

  /// 普通链接 `[文字](url)`：只留文字。
  static final RegExp _link = RegExp(r'\[([^\[\]]+)\]\([^)]*\)');

  /// 裸地址（changelog 里的 PR / commit 链接）。
  static final RegExp _bareUrl = RegExp(r'<?https?://[^\s)>]+>?');

  /// GitHub 自动 changelog 的署名尾巴：` by @user in <地址>`。
  static final RegExp _authorTail = RegExp(r'\s+by\s+@[\w-]+\s+in\s*$');

  /// 只剩 `**Full Changelog**:` 这类标签行（地址已被摘掉）时整行丢弃。
  static final RegExp _changelogLine =
      RegExp(r'^\**Full Changelog:?\**\s*:?\s*$');

  /// 连续空行压缩，以及摘掉图片后留下的多余空格。
  static final RegExp _blankRun = RegExp(r'\n{3,}');
  static final RegExp _extraSpaces = RegExp(r'[ \t]{2,}');

  /// Judul otomatis GitHub (What's Changed) diterjemahkan ke Bahasa
  /// Indonesia supaya dialog update konsisten berbahasa Indonesia.
  static final RegExp _whatsChanged = RegExp(
    r"^\**\s*What'?s? Changed\s*:?\**\s*$",
    caseSensitive: false,
  );

  /// Peta judul bagian China → Indonesia untuk catatan rilis lama yang
  /// masih memakai heading Mandarin (rilis baru sudah ditulis langsung
  /// dalam Bahasa Indonesia di updates.json).
  static const Map<String, String> _zhHeadings = <String, String>{
    '本次更新': 'Pembaruan Ini',
    '新功能': 'Fitur Baru',
    '修复': 'Perbaikan',
    '说明': 'Catatan',
    '升级说明': 'Catatan Pembaruan',
    '界面调整': 'Penyesuaian Antarmuka',
    '体验改进': 'Perbaikan Pengalaman',
    '其他': 'Lainnya',
    '其他修复': 'Perbaikan Lainnya',
    '预发布版本': 'Versi Pra-rilis',
    '多平台下载': 'Unduhan Multi-Platform',
  };

  static String sanitize(String raw) {
    final List<String> lines = <String>[];
    for (final String line in _dropDownloadSection(raw).split('\n')) {
      final String text = _textOnly(line);
      if (_changelogLine.hasMatch(text.trim())) {
        continue;
      }
      lines.add(_translateHeading(text));
    }
    return lines.join('\n').replaceAll(_blankRun, '\n\n').trim();
  }

  /// Terjemahkan judul bagian ke Bahasa Indonesia:
  /// `## 本次更新` → `## Pembaruan Ini`, `What's Changed` → `Apa yang Berubah`.
  /// Baris tanpa `#` juga ditangani (GitHub kadang menulis judul tebal).
  static String _translateHeading(String line) {
    final String trimmed = line.trim();
    final RegExpMatch? heading =
        RegExp(r'^(#{1,6}\s+)(.+)$').firstMatch(trimmed);
    final String title = heading?.group(2) ?? trimmed;
    final String plain = title.replaceAll(RegExp(r'\**'), '').trim();
    if (_whatsChanged.hasMatch(plain)) {
      return line.replaceFirst(title, 'Apa yang Berubah');
    }
    final String? mapped = _zhHeadings[plain];
    if (heading == null || mapped == null) {
      return line;
    }
    return line.replaceFirst(title, mapped);
  }

  /// 去掉「多平台下载」整段：从标题起，到下一个任何级别的标题为止。
  static String _dropDownloadSection(String raw) {
    final List<String> kept = <String>[];
    bool skipping = false;
    for (final String line in raw.split('\n')) {
      final String trimmed = line.trim();
      if (_downloadHeading.hasMatch(trimmed)) {
        skipping = true;
        continue;
      }
      if (skipping && !_anyHeading.hasMatch(trimmed)) {
        // 段内的徽章行与空行一并丢掉。
        continue;
      }
      skipping = false;
      kept.add(line);
    }
    return kept.join('\n');
  }

  /// 单行只剩文字：摘图片、链接留文字、去裸地址与署名尾巴。
  static String _textOnly(String line) {
    return line
        .replaceAll(_image, '')
        .replaceAll(_emptyLink, '')
        .replaceAllMapped(_link, (Match m) => m.group(1)!)
        .replaceAll(_bareUrl, '')
        .replaceFirst(_authorTail, '')
        .replaceAll(_extraSpaces, ' ')
        .trimRight();
  }
}
