import 'dart:typed_data';

import '../mp4_range.dart';
import 'cenc_layout.dart';
import 'dart:math' show min;

import 'mp4_boxes.dart';

/// Membaca `moov` MP4 terenkripsi remote menurut Range dan membangun layout dekripsi.
///
/// Tidak mengunduh seluruh file: pakai satu window memindai box top-level secara berurutan menemukan `moov` (drama "buah" adalah
/// faststart, `moov` ada di kepala file; juga kompatibel file non-faststart dengan `moov` di ekor),
/// lalu ambil kembali secara penuh sesuai kebutuhan.
Future<CencLayout> loadCencLayout({
  required RangeFetcher fetch,
  required List<int> key,
}) async {
  const int window = 1 << 20;
  const int moovLimit = 64 << 20;
  final ({int bytes, int total}) _ = (bytes: 0, total: 0);
    final RangeChunk first = await fetch(0, window - 1);
  Uint8List data = first.bytes;
  final int total = first.total;
  int position = 0;
  int origin = 0;
  for (int i = 0; i < 64; i++) {
    if (position + 16 > origin + data.length) {
      if (position + 16 > total) {
        break;
      }
      origin = position;
      data = (await fetch(origin, min(origin + window, total) - 1)).bytes;
    }
    if (position + 16 > origin + data.length) {
      break;
    }
    final Uint8List head = Uint8List.sublistView(data, position - origin);
    int size = u32(head, 0);
    if (size == 1) {
      size = u64(head, 8);
    } else if (size == 0) {
      size = total - position;
    }
    if (size < 8 || size > total - position) {
      break;
    }
    if (fourcc(head, 4) != 'moov') {
      position += size;
      continue;
    }
    if (size > moovLimit) {
      break;
    }
    if (position + size > origin + data.length) {
      origin = position;
      data = (await fetch(position, position + size - 1)).bytes;
    }
    if (position + size > origin + data.length) {
      break;
    }
    final Uint8List moov = Uint8List.fromList(
      Uint8List.sublistView(data, position - origin, position - origin + size),
    );
    return CencLayout.parse(moov, position, total, key);
  }
  throw const Mp4StructureError('Info indeks yang bisa dibaca tidak ditemukan di video');
}

/// Mengubah kunci konten hex huruf kecil menjadi byte; panjang salah berarti salah ambil kunci.
List<int> decodeContentKey(String hex) {
  if (hex.length != 32) {
    throw const Mp4StructureError('Kunci dekripsi video tidak valid');
  }
  return <int>[
    for (int i = 0; i < hex.length; i += 2)
      int.parse(hex.substring(i, i + 2), radix: 16),
  ];
}
