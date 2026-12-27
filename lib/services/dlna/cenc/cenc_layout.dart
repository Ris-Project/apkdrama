import 'dart:typed_data';

import 'aes_ctr.dart';
import 'cenc_sample_reader.dart';
import 'mp4_boxes.dart';

/// Posisi satu sampel terenkripsi (satu frame) dalam file beserta parameter dekripsinya.
class CencSample {
  CencSample(this.offset, this.size, this.iv) : spans = <int>[0, size];

  final int offset;
  final int size;

  /// 16 byte counter awal: 8 byte terakhir dari 8 byte IV diset nol.
  final Uint8List iv;

  /// Interval sub-sampel (byte teks terang, byte teks terenkripsi) bergantian; saat frame terenkripsi penuh hanya ada satu grup.
  List<int> spans;
}

/// Layout dekripsi satu MP4 CENC (cenc-aes-ctr).
///
/// Berasal dari parse `moov`, oov] adalah salinan yang sudah ditulis ulang: deklarasi enkripsi ditukar di tempat menjadi sepanjang sama
/// `free` / label codec asli, total panjang file dan semua offset tidak berubah, TV membacanya sebagai MP4 biasa.
class CencLayout {
  CencLayout._(this._ctr, this.start, this.moov, this.total, this.samples);

  /// Mengurai [moov] (termasuk header box 8 byte); [start] adalah offsetnya di file,
  /// [total] adalah panjang total file, [key] adalah kunci konten 16 byte.
  factory CencLayout.parse(Uint8List moov, int start, int total, List<int> key) {
    if (key.length != 16) {
      throw const Mp4StructureError('Kunci dekripsi video tidak valid');
    }
    final List<Mp4Box> top = mp4Boxes(moov, 0, moov.length);
    if (top.length != 1 || top.first.type != 'moov') {
      throw const Mp4StructureError();
    }
    final List<CencSample> samples = <CencSample>[];
    for (final Mp4Box track in mp4Boxes(moov, top.first.body, top.first.end)) {
      if (track.type == 'trak') {
        samples.addAll(_trackSamples(moov, track));
      }
    }
    samples.sort((CencSample a, CencSample b) => a.offset.compareTo(b.offset));
    return CencLayout._(
      AesCtr(Aes128(key)),
      start,
      moov,
      total,
      samples,
    );
  }

  final AesCtr _ctr;

  /// `moov` offset awal dalam file dan konten yang ditulis ulang.
  final int start;
  final Uint8List moov;
  final int total;
  final List<CencSample> samples;

  /// Dekripsi in-place data pada offset file [offset]: bagian yang tumpang tindih dengan `moov` diganti dengan
  /// Konten yang ditulis ulang, bagian yang tumpang tindih dengan sampel di-dekode dengan CTR. Panjang tetap sama.
  void apply(int offset, Uint8List data) {
    final int end = offset + data.length;
    final int moovEnd = start + moov.length;
    final int low = offset < start ? start : offset;
    final int high = end < moovEnd ? end : moovEnd;
    if (low < high) {
      data.setRange(low - offset, high - offset, moov, low - start);
    }
    for (int i = _firstSample(offset); i < samples.length && samples[i].offset < end; i++) {
      _applySample(samples[i], offset, end, data);
    }
  }

  int _firstSample(int offset) {
    int low = 0, high = samples.length;
    while (low < high) {
      final int mid = (low + high) >> 1;
      if (samples[mid].offset + samples[mid].size > offset) {
        high = mid;
      } else {
        low = mid + 1;
      }
    }
    return low;
  }

  void _applySample(CencSample sample, int offset, int end, Uint8List data) {
    int position = sample.offset;
    int protectedBytes = 0;
    final List<int> spans = sample.spans;
    for (int i = 0; i + 1 < spans.length; i += 2) {
      position += spans[i];
      final int length = spans[i + 1];
      final int low = position > offset ? position : offset;
      final int high = position + length < end ? position + length : end;
      if (low < high) {
        _ctr.xor(
          data,
          iv: sample.iv,
          start: low - offset,
          end: high - offset,
          keystreamOffset: protectedBytes + low - position,
        );
      }
      position += length;
      protectedBytes += length;
    }
  }

  /// Mengurai tabel sampel satu trek; trek yang tidak terenkripsi mengembalikan daftar kosong.
  static List<CencSample> _trackSamples(Uint8List moov, Mp4Box track) {
    Mp4Box? cursor = track;
    for (final String type in <String>['mdia', 'minf', 'stbl']) {
      cursor = mp4Child(moov, cursor!, type);
      if (cursor == null) {
        throw const Mp4StructureError();
      }
    }
    final Mp4Box table = cursor!;
    final Mp4Box? stsd = mp4Child(moov, table, 'stsd');
    if (stsd == null || stsd.end - stsd.body < 8) {
      throw const Mp4StructureError();
    }
    final List<Mp4Box> entries = mp4Boxes(moov, stsd.body + 8, stsd.end);
    if (entries.isEmpty) {
      throw const Mp4StructureError();
    }
    final Mp4Box entry = entries.first;
    final int? fixed = switch (entry.type) {
      'encv' => 78,
      'enca' => 28,
      _ => null,
    };
    if (fixed == null) {
      return const <CencSample>[];
    }
    if (entries.length != 1 || entry.end - entry.body < fixed) {
      throw const Mp4StructureError();
    }
    final (Uint8List original, int ivSize) = _protection(moov, entry, entry.body + fixed);
    final List<CencSample> samples = CencSampleReader(moov, table, ivSize).read();
    _stripEncryption(moov, entry, entry.body + fixed, table, original);
    return samples;
  }

  /// Membaca `sinf`: skema validasi adalah cenc, mengembalikan encoding asli `frma` dan panjang IV `tenc`.
  static (Uint8List, int) _protection(Uint8List moov, Mp4Box entry, int from) {
    final Mp4Box scope = Mp4Box('', from - 8, from, entry.end);
    final Mp4Box? sinf = mp4Child(moov, scope, 'sinf');
    if (sinf == null) {
      throw const Mp4StructureError();
    }
    final Mp4Box? frma = mp4Child(moov, sinf, 'frma');
    final Mp4Box? schm = mp4Child(moov, sinf, 'schm');
    final Mp4Box? schi = mp4Child(moov, sinf, 'schi');
    if (frma == null || schm == null || schi == null ||
        frma.end - frma.body < 4 || schm.end - schm.body < 8) {
      throw const Mp4StructureError();
    }
    final String scheme = fourcc(moov, schm.body + 4);
    if (scheme != 'cenc') {
      throw Mp4StructureError('Video memakai skema enkripsi yang belum didukung $scheme');
    }
    final Mp4Box? tenc = mp4Child(moov, schi, 'tenc');
    if (tenc == null || tenc.end - tenc.body < 24) {
      throw const Mp4StructureError();
    }
    final int ivSize = moov[tenc.body + 7];
    if (ivSize != 8 && ivSize != 16) {
      throw const Mp4StructureError();
    }
    return (Uint8List.sublistView(moov, frma.body, frma.body + 4), ivSize);
  }

  /// Pseudonymisasi: label encoding asli ditulis kembali, semua deklarasi enkripsi diubah menjadi free dengan panjang sama.
  static void _stripEncryption(
    Uint8List moov,
    Mp4Box entry,
    int from,
    Mp4Box table,
    Uint8List original,
  ) {
    moov.setRange(entry.start + 4, entry.start + 8, original);
    for (final Mp4Box box in mp4Boxes(moov, table.body, table.end)) {
      if (box.type == 'senc' || box.type == 'saiz' || box.type == 'saio') {
        blankType(moov, box.start + 4);
      }
    }
    // pssh (header sistem DRM) menurut spesifikasi adalah sub-box langsung dari moov, tidak ada dalam entri sampel. 
    // Titik awal box diambil dari hasil parsing, bukan nilai hardcode 8: header box largesize adalah 16 byte.
    final Mp4Box top = mp4Boxes(moov, 0, moov.length).first;
    for (final Mp4Box box in mp4Boxes(moov, top.body, top.end)) {
      if (box.type == 'pssh') {
        blankType(moov, box.start + 4);
      }
    }
    for (final Mp4Box box in mp4Boxes(moov, from, entry.end)) {
      if (box.type == 'sinf') {
        blankType(moov, box.start + 4);
      }
    }
  }
}
