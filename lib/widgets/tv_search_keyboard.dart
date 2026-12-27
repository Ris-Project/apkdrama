import 'package:flutter/material.dart';

import '../theme/app_colors.dart';
import 'app_pill_button.dart';

/// Keyboard full-pinyin dalam aplikasi di sisi kiri halaman pencarian TV (kelanjutan issue #135).
///
/// IM sistem TV tidak bisa dipanggil di berbagai box, jadi halaman pencarian di mode remote TV beralih ke keyboard ini:
/// Merangkai string pinyin per tombol lalu memberikannya ke API saran yang ada (API pencarian sendiri tidak mengenali string pinyin penuh, saran mengenali
/// penuh dan prefix), pilih kandidat teks Tionghoa baru kirim pencarian. Setiap tombol adalah kontrol fokusable,
/// Traversal tombol arah, tombol OK mengaktifkan, outline fokus digambar oleh FocusRingOverlay global.
class TvSearchKeyboard extends StatefulWidget {
  const TvSearchKeyboard({
    super.key,
    required this.query,
    required this.onAppend,
    required this.onDelete,
    required this.onClear,
    required this.onSearch,
  });

  /// Pencarian saat ini (draf pinyin atau kata yang telah dikirim).
  final String query;

  /// Tambahkan satu karakter (huruf sudah dikonversi ke kecil sebelum dimasukkan).
  final ValueChanged<String> onAppend;
  final VoidCallback onDelete;
  final VoidCallback onClear;
  final VoidCallback onSearch;

  @override
  State<TvSearchKeyboard> createState() => _TvSearchKeyboardState();
}

class _TvSearchKeyboardState extends State<TvSearchKeyboard> {
  static const List<String> _rows = <String>[
    '1234567890',
    'ABCDEFGHIJ',
    'KLMNOPQRST',
    'UVWXYZ',
  ];

  /// Node fokus tombol pertama: masuk ke halaman, fokus remote keyboard.
  final FocusNode _firstKeyFocus = FocusNode(debugLabel: 'search.tvKey.first');

  @override
  void dispose() {
    _firstKeyFocus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final AppColors colors = context.colors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
          decoration: BoxDecoration(
            color: colors.surface,
            borderRadius: BorderRadius.circular(28),
            border: Border.all(color: colors.hairline, width: 0.8),
          ),
          child: Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  widget.query.isEmpty ? 'Cari drama / judul' : widget.query,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w600,
                    color: widget.query.isEmpty
                        ? colors.textTertiary
                        : colors.textPrimary,
                  ),
                ),
              ),
              Container(
                width: 3,
                height: 24,
                color: colors.brand,
              ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6),
          child: Text(
            widget.query.isEmpty ? 'Tekan huruf di keyboard kiri untuk menyusun pinyin' : '',
            maxLines: 1,
            style: TextStyle(fontSize: 12.5, color: colors.textTertiary),
          ),
        ),
        const SizedBox(height: 10),
        for (int r = 0; r < _rows.length; r++)
          Padding(
            padding: EdgeInsets.only(bottom: r == _rows.length - 1 ? 0 : 8),
            child: Row(
              children: <Widget>[
                for (final String key in _rows[r].split(''))
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.only(right: 7),
                      child: _key(
                        colors,
                        key,
                        onTap: () => widget.onAppend(key.toLowerCase()),
                        autofocus: r == 1 && key == 'A',
                      ),
                    ),
                  ),
                if (r == _rows.length - 1)
                  Expanded(
                    flex: 3,
                    child: Padding(
                      padding: const EdgeInsets.only(right: 7),
                      child: _key(
                        colors,
                        'Hapus',
                        onTap: widget.onDelete,
                        fontSize: 15,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        const SizedBox(height: 8),
        Row(
          children: <Widget>[
            Expanded(
              child: Padding(
                padding: const EdgeInsets.only(right: 7),
                child: _key(colors, 'Kosongkan', onTap: widget.onClear, fontSize: 15),
              ),
            ),
            Expanded(
              flex: 2,
              child: Padding(
                padding: const EdgeInsets.only(right: 7),
                child: _key(
                  colors,
                  'Spasi',
                  onTap: () => widget.onAppend(' '),
                  fontSize: 15,
                ),
              ),
            ),
            Expanded(
              flex: 2,
              child: Padding(
                padding: const EdgeInsets.only(right: 7),
                child: AppPillButton(
                  label: 'Cari',
                  onPressed: widget.onSearch,
                  height: 56,
                  fontSize: 16,
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _key(
    AppColors colors,
    String label, {
    required VoidCallback onTap,
    bool autofocus = false,
    double fontSize = 20,
  }) {
    return Material(
      color: colors.surface,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        onTap: onTap,
        focusNode: autofocus ? _firstKeyFocus : null,
        autofocus: autofocus,
        borderRadius: BorderRadius.circular(12),
        child: Container(
          height: 56,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: colors.hairline, width: 0.8),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: fontSize,
              fontWeight: FontWeight.w600,
              color: colors.textPrimary,
            ),
          ),
        ),
      ),
    );
  }
}
