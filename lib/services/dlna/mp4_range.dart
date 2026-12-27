import 'dart:typed_data';

/// Data yang diambil sekali menurut Range: [bytes] dan total panjang file [total].
class RangeChunk {
  const RangeChunk(this.bytes, this.total);

  final Uint8List bytes;
  final int total;
}

/// Mengambil rentang tertutup `[start, end]` dari [uri], dan melaporkan total panjang file.
typedef RangeFetcher = Future<RangeChunk> Function(int start, int end);

/// Mem-parse header permintaan `Range`; [total] null berarti panjang tidak diketahui.
///
/// Mengembalikan (mulai, berhenti, apakah valid). Tanpa header Range berarti seluruh file.
({int start, int end, bool valid}) parseRangeHeader(String? header, int total) {
  if (header == null || header.isEmpty) {
    return (start: 0, end: total - 1, valid: true);
  }
  if (!header.startsWith('bytes=') || header.contains(',')) {
    return (start: 0, end: 0, valid: false);
  }
  final List<String> parts = header.substring(6).split('-');
  if (parts.length != 2) {
    return (start: 0, end: 0, valid: false);
  }
  final String first = parts[0].trim();
  final String last = parts[1].trim();
  if (first.isEmpty) {
    final int? suffix = int.tryParse(last);
    if (suffix == null || suffix <= 0) {
      return (start: 0, end: 0, valid: false);
    }
    final int start = total - suffix > 0 ? total - suffix : 0;
    return (start: start, end: total - 1, valid: true);
  }
  final int? start = int.tryParse(first);
  if (start == null || start < 0 || start >= total) {
    return (start: 0, end: 0, valid: false);
  }
  int end = total - 1;
  if (last.isNotEmpty) {
    final int? requested = int.tryParse(last);
    if (requested == null || requested < start) {
      return (start: 0, end: 0, valid: false);
    }
    if (requested < end) {
      end = requested;
    }
  }
  return (start: start, end: end, valid: true);
}
