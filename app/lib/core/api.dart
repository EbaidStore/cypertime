import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

class ApiError implements Exception {
  const ApiError(this.status, this.message, {this.code});
  final String? code;
  final int status;
  final String message;
  @override
  String toString() => message;
}

class ShopApi {
  ShopApi(this.origin, {this.token});
  final Uri origin;
  final String? token;

  static bool localAddress(Uri uri) {
    final h = uri.host.toLowerCase();
    final ip = _ipv4(h);
    return h == 'localhost' || h.endsWith('.localhost') || h == '::1' ||
        h.endsWith('.local') || (ip != null &&
        (ip[0] == 127 || ip[0] == 10 ||
         (ip[0] == 192 && ip[1] == 168) ||
         (ip[0] == 172 && ip[1] >= 16 && ip[1] <= 31)));
  }

  bool get local => localAddress(origin);
  String get networkLabel => local ? 'محلي' :
      origin.host == 'cybertime.runasp.net' ? 'سحابي' : 'خارجي';
  Duration get readTimeout => Duration(seconds: local ? 3 : 8);

  Future<bool> health() async {
    try {
      final r = await request('/api/health', timeout: readTimeout);
      return r is Map && r['ok'] == true && r['service'] == 'cybercafe' && r['dbOk'] == true;
    } catch (_) { return false; }
  }

  static Uri parseOrigin(String value, {bool allowLocalHttp = false}) {
    final uri = Uri.parse(value.trim());
    final b = _ipv4(uri.host);
    final host = uri.host.toLowerCase();
    final isLocal =
        host == 'localhost' ||
        host.endsWith('.localhost') ||
        (b != null &&
            (b[0] == 127 ||
                b[0] == 10 ||
                (b[0] == 192 && b[1] == 168) ||
                (b[0] == 172 && b[1] >= 16 && b[1] <= 31)));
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
    Duration timeout = const Duration(seconds: 10),
  }) async {
    final verb = method ?? (body == null ? 'GET' : 'POST');
    final target = origin.resolve(path);
    if (target.origin != origin.origin || !path.startsWith('/')) {
      throw const FormatException('عنوان API غير صالح');
    }
    // package:http works the same on Android, iOS, Windows, Linux and the web.
    final client = http.Client();
    try {
      return await (() async {
        final req = http.Request(verb, target)
          ..followRedirects = false
          ..headers['Accept'] = 'application/json';
        if (token != null) req.headers['Authorization'] = 'Bearer $token';
        if (body != null) {
          req.headers['Content-Type'] = 'application/json; charset=utf-8';
          req.body = jsonEncode(body);
        }
        final res = await client.send(req);
        final bytes = BytesBuilderGuard();
        await for (final chunk in res.stream) {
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
            code: data is Map ? data['code']?.toString() : null,
          );
        }
        if (data == null) {
          throw const FormatException('رد السيرفر مش بالصيغة المتوقعة');
        }
        return data;
      })().timeout(timeout);
    } on TimeoutException {
      throw ApiError(0, local
          ? 'سيرفر المحل اتأخر في الرد. راجع تشغيله وشبكة المحل.'
          : 'السيرفر الخارجي اتأخر في الرد. راجع الإنترنت وحالة السيرفر.');
    } on http.ClientException {
      throw ApiError(0, local
          ? 'تعذر الاتصال بسيرفر الشبكة المحلية. راجع عنوانه وشبكة المحل.'
          : 'تعذر الاتصال بالسيرفر الخارجي.');
    } finally {
      client.close();
    }
  }

  static List<int>? _ipv4(String host) {
    final parts = host.split('.');
    if (parts.length != 4) return null;
    final out = <int>[];
    for (final p in parts) {
      final n = int.tryParse(p);
      if (n == null ||
          n < 0 ||
          n > 255 ||
          p.isEmpty ||
          (p.length > 1 && p.startsWith('0')))
        return null;
      out.add(n);
    }
    return out;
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
