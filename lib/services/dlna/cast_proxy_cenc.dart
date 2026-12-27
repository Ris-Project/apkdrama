part of 'cast_proxy.dart';

/// Penerusan stream terenkripsi: menarik dari sumber menurut Range TV, didekripsi streaming lalu ditulis keluar.
extension on CastProxyServer {
  /// TV menerima file MP4 biasa dengan panjang dan offset yang sama dengan file aslinya.
  Future<void> _serveDecrypted(
    HttpRequest request,
    CastMedia media,
    CencLayout layout,
  ) async {
    final String? header = request.headers.value(HttpHeaders.rangeHeader);
    final ({int start, int end, bool valid}) range =
        parseRangeHeader(header, layout.total);
    final HttpResponse out = request.response;
    out.headers
      ..set(HttpHeaders.contentTypeHeader, 'video/mp4')
      ..set(HttpHeaders.acceptRangesHeader, 'bytes')
      ..set(HttpHeaders.cacheControlHeader, 'no-store');
    if (!range.valid) {
      out.headers.set(HttpHeaders.contentRangeHeader, 'bytes */${layout.total}');
      await CastProxyServer._reply(out, HttpStatus.requestedRangeNotSatisfiable);
      return;
    }
    out.statusCode = header == null ? HttpStatus.ok : HttpStatus.partialContent;
    out.headers.set(HttpHeaders.contentLengthHeader, range.end - range.start + 1);
    if (header != null) {
      out.headers.set(
        HttpHeaders.contentRangeHeader,
        'bytes ${range.start}-${range.end}/${layout.total}',
      );
    }
    if (request.method == 'HEAD') {
      await out.close();
      return;
    }
    // Seluruh permintaan file ini tanpa Range: spesifikasi mengizinkan server untuk merespons permintaan Range dengan 200 (seluruh file),
    // But origin side only recognizes 206; full download requires the entire file, fetch as normal request.
    final bool whole = range.start == 0 && range.end == layout.total - 1;
    final HttpClientResponse response = _client == null
        ? throw const CastUpstreamException('Cast berakhir')
        : await _openUpstream(
            _client!,
            _userAgent,
            CastProxyServer._candidates(media),
            whole ? null : 'bytes=${range.start}-${range.end}',
            requirePartial: !whole,
          );
    int offset = range.start;
    await for (final List<int> chunk in response) {
      final Uint8List bytes =
          chunk is Uint8List ? chunk : Uint8List.fromList(chunk);
      layout.apply(offset, bytes);
      offset += bytes.length;
      out.add(bytes);
      // Tunggu perangkat mengambil blok ini baru kembali ke sumber blok berikutnya: saat dijeda tidak borong bandwidth sia-sia.
      await out.flush();
    }
    await out.close();
  }
}
