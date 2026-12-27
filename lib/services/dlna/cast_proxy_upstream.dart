part of 'cast_proxy.dart';

/// Menarik dari sumber: mengganti permintaan perangkat dengan UA resmi ke CDN video, alamat utama gagal ganti alamat cadangan.
extension on CastProxyServer {
  /// coba alamat alternatif satu per satu; ganti ke alamat cadang jika alamat utama gagal.
  Future<HttpClientResponse> _openUpstream(
    HttpClient client,
    String userAgent,
    List<Uri> candidates,
    String? range, {
    bool requirePartial = false,
  }) async {
    Object? failure;
    for (final Uri uri in candidates) {
      try {
        return await _requestUpstream(
          client, userAgent, uri, range, requirePartial: requirePartial);
      } catch (error) {
        failure = error;
      }
    }
    throw CastUpstreamException(_describeFailure(failure));
  }

  Future<HttpClientResponse> _requestUpstream(
    HttpClient client,
    String userAgent,
    Uri uri,
    String? range, {
    required bool requirePartial,
  }) async {
    final HttpClientRequest request =
        await client.getUrl(uri).timeout(const Duration(seconds: 10));
    request.headers.set(HttpHeaders.userAgentHeader, userAgent);
    // Forward byte stream apa adanya, hindari hilangnya header encoding setelah kompresi upstream yang menyebabkan TV tidak bisa dekode.
    request.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');
    if (range != null) {
      request.headers.set(HttpHeaders.rangeHeader, range);
    }
    final HttpClientResponse response =
        await request.close().timeout(const Duration(seconds: 15));
    final bool whole = response.statusCode == HttpStatus.ok && range == null;
    if (response.statusCode == HttpStatus.partialContent || whole) {
      return response;
    }
    final int status = response.statusCode;
    await response.listen((_) {}).cancel();
    if (status == HttpStatus.forbidden) {
      throw const CastUpstreamException('Alamat video kedaluwarsa, akhiri cast lalu mulai ulang');
    }
    throw CastUpstreamException('Server video mengembalikan HTTP $status');
  }


  int? _totalOf(HttpClientResponse response) {
    final List<String>? parts =
        response.headers[HttpHeaders.contentRangeHeader];
    final String? total = parts?.firstOrNull?.split('/').lastOrNull;
    return int.tryParse(total ?? '') ?? (response.contentLength >= 0 ? response.contentLength : null);
  }

  static String _describeFailure(Object? failure) => failure is CastUpstreamException
      ? failure.message
      : 'Tidak bisa menyambung ke server video: $failure';
}
