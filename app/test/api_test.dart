import 'dart:convert';
import 'dart:io';

import 'package:cybertime_app/core/api.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'production origin requires HTTPS; test HTTP is restricted to local IPv4',
    () {
      expect(ShopApi.parseOrigin('https://shop.example').host, 'shop.example');
      for (final invalid in [
        'http://192.168.0.5',
        'https://user@shop.example',
        'https://shop.example/a',
      ]) {
        expect(() => ShopApi.parseOrigin(invalid), throwsFormatException);
      }
      expect(
        ShopApi.parseOrigin(
          'http://192.168.0.5:5080',
          allowLocalHttp: true,
        ).port,
        5080,
      );
      expect(
        () => ShopApi.parseOrigin('http://shop.example', allowLocalHttp: true),
        throwsFormatException,
      );
    },
  );

  test(
    'auth request reads JSON and does not forward credentials on redirect',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      var directCalls = 0;
      final errors = <String>[];
      server.listen((r) async {
        if (r.uri.path == '/redirect') {
          r.response
            ..statusCode = 302
            ..headers.set('location', '/unexpected');
        } else if (r.uri.path == '/unexpected') {
          directCalls++;
        } else {
          if (r.method != 'POST') errors.add('expected POST');
          if (r.headers.value('authorization') != 'Bearer fake-test-token')
            errors.add('missing authorization');
          if (jsonDecode(await utf8.decoder.bind(r).join())['value'] != 30)
            errors.add('wrong JSON');
          r.response.write('{"ok":true}');
        }
        await r.response.close();
      });
      final api = ShopApi(
        Uri.parse('http://127.0.0.1:${server.port}'),
        token: 'fake-test-token',
      );
      expect(await api.request('/api/test', body: {'value': 30}), {'ok': true});
      await expectLater(
        api.request('/redirect'),
        throwsA(isA<ApiError>().having((e) => e.status, 'status', 302)),
      );
      expect(errors, isEmpty);
      expect(directCalls, 0);
    },
  );
}
