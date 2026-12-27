import 'package:flutter/material.dart';

/// Baris judul yang dipakai bersama overlay bawah halaman putar (pilih episode / kualitas / kecepatan / timer).
class PlayerSheetHeader extends StatelessWidget {
  const PlayerSheetHeader({
    super.key,
    required this.title,
    required this.subtitle,
  });

  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 14, 10, 8),
      child: Row(
        children: <Widget>[
          Flexible(
            child: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w700,
                color: Colors.white,
              ),
            ),
          ),
          const SizedBox(width: 8),
          // Subtitle memenuhi sisa lebar di sebelah kanan judul dan dapat menyusut: ukuran besar atau layar sempit akan terpotong,
          // jangan menekan tombol keluar keluar dari layar. Di sini tidak bisa menambah Spacer lagi—Flexible dan Spacer
          // Flex dari keduanya adalah 1, akan membagi lebar tersisa menjadi dua, sehingga tombol penutapan melayang ke tengah.
          Expanded(
            child: Text(
              subtitle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11.5,
                color: Colors.white.withValues(alpha: 0.48),
              ),
            ),
          ),
          IconButton(
            tooltip: 'Tutup',
            onPressed: () => Navigator.of(context).pop(),
            icon: Icon(
              Icons.close_rounded,
              size: 20,
              color: Colors.white.withValues(alpha: 0.72),
            ),
            constraints: const BoxConstraints.tightFor(width: 40, height: 40),
          ),
        ],
      ),
    );
  }
}
