import 'dart:io';

import 'package:cybercafe_admin/api.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

Future<void> loadTestFonts(WidgetTester tester) async {
  final icons =
      Platform.environment['CYBERCAFE_ICON_FONT'] ??
      '/home/sandbox/flutter/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf';
  await tester.runAsync(() async {
    final arabic = FontLoader('Almarai')
      ..addFont(rootBundle.load('assets/fonts/Almarai-Regular.ttf'))
      ..addFont(rootBundle.load('assets/fonts/Almarai-Bold.ttf'));
    await arabic.load();
    await (FontLoader(
      'MaterialIcons',
    )..addFont(File(icons).readAsBytes().then(ByteData.sublistView))).load();
  });
}

/// Stand-in for the platform endpoints, with the same shapes the API returns.
class FakeAdminApi extends ShopApi {
  FakeAdminApi(super.origin, {super.token});

  @override
  Future<dynamic> request(
    String path, {
    Map<String, dynamic>? body,
    String? method,
  }) async {
    if (path == '/api/auth/login') {
      if (body?['password'] == 'platform-secret') {
        return {
          'token': 'fake-token',
          'user': {
            'id': 1,
            'username': 'platform',
            'fullName': 'مالك النظام',
            'role': 'platform',
          },
        };
      }
      throw const ApiError(401, 'اسم الدخول أو كلمة السر غلط');
    }
    if (path == '/api/platform/summary') {
      return {
        'shops': 12,
        'active': 8,
        'suspended': 1,
        'expired': 2,
        'expiringSoon': 1,
        'archived': 1,
        'trial': 2,
        'devices': 47,
        'users': 23,
        'invoices': 1840,
        'tenantRevenue': 152300.5,
        'subscriptionMonth': 5400.0,
        'subscriptionToday': 300.0,
        'subscriptionTotal': 61200.0,
        'salesMonth': 18,
        'codesUnused': 9,
        'codesUsed': 31,
        'month': '2026-12',
      };
    }
    if (path == '/api/platform/plans') {
      return [
        {
          'id': 'trial',
          'name': 'تجربة',
          'tagline': '',
          'deviceLimit': 2,
          'features': [],
          'monthly': 0,
          'yearly': 0,
        },
        {
          'id': 'basic',
          'name': 'أساسي',
          'tagline': '',
          'deviceLimit': 4,
          'features': [],
          'monthly': 300,
          'yearly': 3000,
        },
        {
          'id': 'pro',
          'name': 'احترافي',
          'tagline': '',
          'deviceLimit': 10,
          'features': [],
          'monthly': 500,
          'yearly': 5000,
        },
      ];
    }
    if (path.endsWith('/extend')) {
      expect(body?['months'], isNotNull);
      return {
        'ok': true,
        'expiresAt': '2027-02-20T00:00:00Z',
        'previousExpiresAt': '2027-01-20T00:00:00Z',
        'plan': 'pro',
        'billing': 'monthly',
        'deviceLimit': 10,
        'days': 31,
      };
    }
    if (path.endsWith('/expiry')) {
      expect(body?['date'], '2027-03-31');
      return {
        'ok': true,
        'expiresAt': '2027-03-31T23:59:59Z',
        'previousExpiresAt': '2027-02-20T00:00:00Z',
      };
    }
    if (path.endsWith('/owner-password')) {
      return {
        'ok': true,
        'username': 'owner1',
        'password': 'Temp-Pass-9931',
        'generated': true,
      };
    }
    if (path.endsWith('/status')) {
      return {'ok': true, 'status': body?['status']};
    }
    if (method == 'PUT' && path.startsWith('/api/platform/shops/')) {
      expect(body?['deviceLimit'], isNotNull);
      return {
        'ok': true,
        'plan': body?['plan'],
        'billing': body?['billing'],
        'deviceLimit': body?['deviceLimit'],
      };
    }
    if (path.startsWith('/api/platform/codes?')) {
      final items = [
        {
          'id': 1,
          'code': 'CYB-AAAA-BBBB-CCCC-DDDD',
          'shopId': 1,
          'shop': 'محل تجريبي',
          'plan': 'monthly',
          'tier': 'pro',
          'days': 31,
          'price': 500.0,
          'state': 'unused',
          'createdAt': '2026-12-01T00:00:00Z',
          'validUntil': '2027-03-01T00:00:00Z',
          'usedAt': null,
          'note': null,
        },
        {
          'id': 2,
          'code': 'CYB-EEEE-FFFF-GGGG-HHHH',
          'shopId': 2,
          'shop': 'كافيه النصر',
          'plan': 'monthly',
          'tier': 'basic',
          'days': 31,
          'price': 300.0,
          'state': 'used',
          'createdAt': '2026-11-01T00:00:00Z',
          'validUntil': '2027-02-01T00:00:00Z',
          'usedAt': '2026-11-02T00:00:00Z',
          'note': null,
        },
      ];
      return {
        'items': items,
        'total': items.length,
        'counts': {
          'all': 2,
          'unused': 1,
          'used': 1,
          'revoked': 0,
          'expired': 0,
        },
      };
    }
    if (path == '/api/platform/codes') {
      expect(body?['shopId'], isNotNull);
      return {
        'ok': true,
        'id': 9,
        'code': 'CYB-NEW1-NEW2-NEW3-NEW4',
        'plan': 'monthly',
        'tier': 'basic',
        'days': 31,
        'price': 300.0,
        'shop': 'محل تجريبي',
        'validUntil': '2027-03-01T00:00:00Z',
      };
    }
    if (path.startsWith('/api/platform/codes/') && path.endsWith('/revoke')) {
      return {'ok': true};
    }
    if (path.startsWith('/api/platform/payments')) {
      return {
        'month': '2026-12',
        'months': ['2026-12', '2026-11'],
        'items': [
          {
            'id': 1,
            'shop': 'محل تجريبي',
            'shopId': 1,
            'kind': 'renewal',
            'amount': 500.0,
            'tier': 'pro',
            'billing': 'monthly',
            'days': 31,
            'note': null,
            'at': '2026-12-01T00:00:00Z',
            'by': 'platform',
            'refunded': false,
          },
          {
            'id': 2,
            'shop': 'كافيه النصر',
            'shopId': 2,
            'kind': 'code',
            'amount': 300.0,
            'tier': 'basic',
            'billing': 'monthly',
            'days': 31,
            'note': 'كود',
            'at': '2026-12-03T00:00:00Z',
            'by': 'platform',
            'refunded': false,
          },
        ],
        'monthTotal': 800.0,
        'monthCount': 2,
        'allTotal': 2100.0,
        'refundedMonth': 0.0,
      };
    }
    if (path == '/api/platform/storefront' && method == 'PUT') {
      return {'url': body?['url'], 'whatsAppUrl': body?['whatsAppUrl']};
    }
    if (path == '/api/platform/storefront') {
      return {'url': 'https://elshenawystore.runasp.net/', 'whatsAppUrl': ''};
    }
    if (path == '/api/platform/password') {
      if (body?['currentPassword'] != 'old-password') {
        throw const ApiError(400, 'كلمة السر الحالية غلط');
      }
      return {'ok': true};
    }
    if (path == '/api/platform/shops') {
      return [
        {
          'id': 1,
          'name': 'محل تجريبي',
          'ownerName': 'صاحب المحل',
          'phone': '01000000000',
          'plan': 'pro',
          'billing': 'monthly',
          'status': 'active',
          'licenseKey': 'CC-TEST-0001',
          'deviceLimit': 8,
          'notes': null,
          'archived': false,
          'expiresAt': '2027-01-20T00:00:00Z',
          'createdAt': '2026-09-01T00:00:00Z',
          'expired': false,
          'daysLeft': 39,
          'devices': 6,
          'staff': 2,
          'invoices': 210,
          'revenue': 18400.0,
          'ownerUsername': 'owner1',
          'ownerActive': true,
          'paidTotal': 900.0,
          'lastPaymentAt': '2026-12-01T00:00:00Z',
        },
        {
          'id': 2,
          'name': 'كافيه النصر',
          'ownerName': 'محمود',
          'phone': null,
          'plan': 'basic',
          'billing': 'monthly',
          'status': 'active',
          'licenseKey': 'CC-TEST-0002',
          'deviceLimit': 4,
          'notes': 'بيجدد كل شهر',
          'archived': false,
          'expiresAt': '2026-12-19T00:00:00Z',
          'createdAt': '2026-06-01T00:00:00Z',
          'expired': false,
          'daysLeft': 7,
          'devices': 3,
          'staff': 1,
          'invoices': 96,
          'revenue': 7400.0,
          'ownerUsername': 'owner2',
          'ownerActive': true,
          'paidTotal': 300.0,
          'lastPaymentAt': '2026-11-19T00:00:00Z',
        },
        {
          'id': 3,
          'name': 'جيم زون',
          'ownerName': 'سامح',
          'phone': null,
          'plan': 'basic',
          'billing': 'yearly',
          'status': 'active',
          'licenseKey': 'CC-TEST-0003',
          'deviceLimit': 4,
          'notes': null,
          'archived': false,
          'expiresAt': '2026-11-30T00:00:00Z',
          'createdAt': '2025-11-30T00:00:00Z',
          'expired': true,
          'daysLeft': -12,
          'devices': 2,
          'staff': 0,
          'invoices': 40,
          'revenue': 2100.0,
          'ownerUsername': 'owner3',
          'ownerActive': false,
          'paidTotal': 0,
          'lastPaymentAt': null,
        },
      ];
    }
    throw ApiError(404, 'المسار ده مش موجود: $path');
  }
}
