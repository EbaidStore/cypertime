import 'dart:async';
import 'dart:convert';
import 'dart:io';

class ApiError implements Exception {
  const ApiError(this.status, this.message);
  final int status;
  final String message;
  @override
  String toString() => message;
}

class ShopApi {
  ShopApi(this.origin, {this.token});
  final Uri origin;
  final String? token;

  static Uri parseOrigin(String value, {bool allowLocalHttp = false}) {
    final uri = Uri.parse(value.trim());
    final ip = InternetAddress.tryParse(uri.host);
    final b = ip?.rawAddress;
    final isLocal =
        b?.length == 4 &&
        (b![0] == 127 ||
            b[0] == 10 ||
            (b[0] == 192 && b[1] == 168) ||
            (b[0] == 172 && b[1] >= 16 && b[1] <= 31));
    if (uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        (uri.path.isNotEmpty && uri.path != '/') ||
        uri.hasQuery ||
        uri.hasFragment ||
        !(uri.scheme == 'https' ||
            (allowLocalHttp && isLocal && uri.scheme == 'http'))) {
      throw const FormatException(
        'اكتب عنوان السيرفر بـ HTTPS من غير مسار إضافي',
      );
    }
    return uri;
  }

  Future<dynamic> request(
    String path, {
    Map<String, dynamic>? body,
    String? method,
  }) async {
    final verb = method ?? (body == null ? 'GET' : 'POST');
    final target = origin.resolve(path);
    if (target.origin != origin.origin || !path.startsWith('/')) {
      throw const FormatException('عنوان API غير صالح');
    }
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 5);
    try {
      return await (() async {
        final req = await client.openUrl(verb, target);
        req.followRedirects = false;
        req.headers.set(HttpHeaders.acceptHeader, 'application/json');
        if (token != null)
          req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
        if (body != null) {
          req.headers.contentType = ContentType.json;
          req.write(jsonEncode(body));
        }
        final res = await req.close();
        final bytes = BytesBuilderGuard();
        await for (final chunk in res) {
          bytes.add(chunk);
        }
        dynamic data;
        try {
          data = jsonDecode(utf8.decode(bytes.take()));
        } on FormatException {
          data = null;
        }
        if (res.statusCode >= 300) {
          throw ApiError(
            res.statusCode,
            data is Map && data['error'] is String
                ? data['error'] as String
                : 'السيرفر رجّع خطأ (${res.statusCode})',
          );
        }
        if (data == null)
          throw const FormatException('رد السيرفر مش بالصيغة المتوقعة');
        return data;
      })().timeout(const Duration(seconds: 10));
    } finally {
      client.close(force: true);
    }
  }
}

class BytesBuilderGuard {
  final List<int> _bytes = [];
  void add(List<int> chunk) {
    if (_bytes.length + chunk.length > 4 * 1024 * 1024) {
      throw const FormatException('رد السيرفر أكبر من المسموح');
    }
    _bytes.addAll(chunk);
  }

  List<int> take() => _bytes;
}
