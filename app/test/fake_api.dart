import 'dart:io';

import 'package:cybertime_app/core/api.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// Loads the bundled Arabic font and the Material icon font so widget tests
/// measure and paint the same way the real app does.
Future<void> loadTestFonts(WidgetTester tester) async {
  // Found from the running Flutter SDK, so the tests work on any machine (Windows, CI, Linux).
  final root = Platform.environment['FLUTTER_ROOT'] ??
      File(Platform.resolvedExecutable).parent.parent.parent.parent.parent.parent.path;
  final icons = Platform.environment['CYBERCAFE_ICON_FONT'] ??
      [root, 'bin', 'cache', 'artifacts', 'material_fonts', 'MaterialIcons-Regular.otf']
          .join(Platform.pathSeparator);
  await tester.runAsync(() async {
    final arabic = FontLoader('Almarai')
      ..addFont(rootBundle.load('assets/fonts/Almarai-Regular.ttf'))
      ..addFont(rootBundle.load('assets/fonts/Almarai-Bold.ttf'));
    await arabic.load();
    await (FontLoader('MaterialIcons')
          ..addFont(File(icons).readAsBytes().then(ByteData.sublistView)))
        .load();
  });
}

/// A small in-memory stand-in for the real server, used by the widget tests and
/// the screen captures. It mirrors the shapes the ASP.NET API returns.
class FakeState {
  FakeState() {
    devices = [
      {
        'id': 1,
        'name': 'PS4-01',
        'type': 'ps4',
        'online': true,
        'isVirtual': false,
        'hourlyRate': 25.0,
        'doubleRate': 35.0,
        'multiRate': 50.0,
        'defaultMinutes': 30,
        'paired': true,
        'session': {
          'id': 11,
          'deviceId': 1,
          'state': 'running',
          'plannedMinutes': 30,
          'remainingSeconds': 1238,
          'rate': 25.0,
          'timeCharge': 4.2,
          'itemsTotal': 15.0,
          'total': 19.2,
          'items': <Map<String, dynamic>>[
            {
              'id': 5,
              'menuItemId': 1,
              'name': 'بيبسي',
              'qty': 1,
              'unitPrice': 15.0,
              'total': 15.0,
            },
          ],
        },
      },
      {
        'id': 2,
        'name': 'PS4-02',
        'type': 'ps4',
        'online': true,
        'isVirtual': false,
        'hourlyRate': 25.0,
        'defaultMinutes': 60,
        'paired': true,
        'session': null,
      },
      {
        'id': 3,
        'name': 'PS4-03',
        'type': 'ps4',
        'online': false,
        'isVirtual': false,
        'hourlyRate': 20.0,
        'defaultMinutes': 60,
        'paired': true,
        'session': null,
      },
    ];
  }

  Map<String, dynamic> user = {
    'id': 1,
    'username': 'demo-owner',
    'fullName': 'أمير',
    'role': 'owner',
    'active': true,
  };
  Map<String, dynamic> shop = {
    'id': 1,
    'name': 'سيبر تايم | محل تجريبي',
    'plan': 'trial',
    'status': 'active',
    'expiresAt': '2027-01-05T00:00:00Z',
    'expired': false,
    'daysLeft': 20,
  };
  late List<Map<String, dynamic>> devices;
  final List<Map<String, dynamic>> menu = [
    {'id': 1, 'name': 'بيبسي', 'price': 15.0, 'stock': 24, 'low': false, 'lowStockAt': 5, 'category': 'مشروبات باردة'},
    {'id': 2, 'name': 'شاي', 'price': 10.0, 'stock': 4, 'low': true, 'lowStockAt': 5, 'category': 'مشروبات ساخنة'},
    {'id': 3, 'name': 'مياه معدنية', 'price': 5.0, 'stock': 30, 'low': false, 'lowStockAt': 8, 'category': 'مشروبات باردة'},
    {'id': 4, 'name': 'شيبسي', 'price': 10.0, 'stock': 0, 'low': true, 'lowStockAt': 6, 'category': 'سناكس'},
  ];
  final List<Map<String, dynamic>> suppliers = [
    {'id': 1, 'name': 'شركة المشروبات', 'phone': '0100 123 4567', 'notes': 'توريد يوم الحد', 'active': true},
    {'id': 2, 'name': 'سناكس مصر', 'phone': '0111 987 6543', 'notes': '', 'active': true},
  ];
  final List<Map<String, dynamic>> purchases = [
    {
      'id': 7,
      'supplierId': 1,
      'supplier': 'شركة المشروبات',
      'invoiceNo': 'INV-2041',
      'total': 240.0,
      'paid': 100.0,
      'due': 140.0,
      'note': 'توريد الأسبوع',
      'at': '2026-12-11 18:20',
      'by': 'أمير',
      'lines': [
        {'menuItemId': 1, 'name': 'بيبسي', 'qty': 24, 'unitCost': 10.0, 'total': 240.0},
      ],
    },
  ];
  final List<Map<String, dynamic>> moves = [
    {'id': 4, 'menuItemId': 2, 'name': 'شاي', 'kind': 'stocktake', 'qty': -5, 'unitCost': 0.0, 'note': 'جرد آخر اليوم', 'at': '2026-12-11 23:10', 'by': 'أمير'},
    {'id': 3, 'menuItemId': 1, 'name': 'بيبسي', 'kind': 'return', 'qty': -4, 'unitCost': 10.0, 'note': 'تالف', 'at': '2026-12-11 19:05', 'by': 'أمير'},
    {'id': 2, 'menuItemId': 1, 'name': 'بيبسي', 'kind': 'purchase', 'qty': 24, 'unitCost': 10.0, 'note': 'شركة المشروبات', 'at': '2026-12-11 18:20', 'by': 'أمير'},
    {'id': 1, 'menuItemId': 1, 'name': 'بيبسي', 'kind': 'sale', 'qty': -1, 'unitCost': 0.0, 'note': 'جلسة PS4-01', 'at': '2026-12-11 17:40', 'by': 'أحمد'},
  ];
  final List<Map<String, dynamic>> users = [
    {
      'id': 1,
      'username': 'demo-owner',
      'fullName': 'أمير',
      'role': 'owner',
      'active': true,
    },
    {
      'id': 2,
      'username': 'ahmed',
      'fullName': 'أحمد',
      'role': 'cashier',
      'active': true,
    },
  ];
  final List<Map<String, dynamic>> alarms = [
    {
      'id': 1,
      'deviceName': 'PS4-03',
      'type': 'offline',
      'message': 'الجهاز مش بيرد على الشبكة',
      'acked': false,
    },
  ];
  final List<Map<String, dynamic>> invoices = [
    {
      'id': 1,
      'number': 'INV-001',
      'total': 27.5,
      'lines': [
        {'description': 'وقت لعب · 30 دقيقة', 'total': 12.5},
        {'description': 'بيبسي', 'total': 15.0},
      ],
    },
  ];
  Map<String, dynamic> settings = {
    'shopName': 'سيبر تايم | محل تجريبي',
    'defaultMinutes': 60,
    'powerAction': 'rest_mode',
    'autoLock': true,
    'closeGame': true,
  };
  String code = 'K7QP24';
  int nextId = 50;
  final List<String> calls = [];

  Map<String, dynamic>? sessionFor(int deviceId) {
    for (final device in devices) {
      final session = device['session'] as Map<String, dynamic>?;
      if (device['id'] == deviceId && session != null) return session;
    }
    return null;
  }

  Map<String, dynamic>? findSession(int id) {
    for (final device in devices) {
      final session = device['session'] as Map<String, dynamic>?;
      if (session != null && session['id'] == id) return session;
    }
    return null;
  }

  Map<String, dynamic> deviceOfSession(int sessionId) => devices.firstWhere(
    (d) => (d['session'] as Map?)?['id'] == sessionId,
  );

  Map<String, dynamic> summary() {
    final online = devices.where((d) => d['online'] == true).length;
    final active = devices.where((d) => d['session'] != null).length;
    return {
      'todayTotal': 27.5,
      'openAlarms': alarms.length,
      'lowStock': menu.where((m) => m['low'] == true).length,
      'activeSessions': active,
      'devicesOnline': online,
      'devicesTotal': devices.length,
    };
  }
}

class FakeApi extends ShopApi {
  FakeApi(super.origin, {super.token, FakeState? state})
    : state = state ?? sharedFakeState;

  static FakeState sharedFakeState = FakeState();
  final FakeState state;

  Map<String, dynamic> sessionView(Map<String, dynamic> session) => {
    ...session,
    'items': (session['items'] as List? ?? []),
  };

  @override
  Future<dynamic> request(
    String path,
    {Map<String, dynamic>? body,
    String? method,
    Duration timeout = const Duration(seconds: 10)}
  ) async {
    final verb = method ?? (body == null ? 'GET' : 'POST');
    state.calls.add('$verb $path');
    final parts = path.split('?').first.split('/').where((p) => p.isNotEmpty).toList();

    // auth
    if (path == '/api/auth/login') {
      return {'token': 'fixture', 'user': state.user, 'shop': state.shop};
    }
    if (path == '/api/auth/me') {
      return {'user': state.user, 'shop': state.shop};
    }
    if (path == '/api/auth/logout') return {'ok': true};
    if (path.startsWith('/api/auth/register/')) {
      return {'token': 'fixture', 'user': state.user, 'shop': state.shop};
    }

    // devices
    if (path == '/api/devices' && verb == 'GET') return state.devices;
    if (path == '/api/devices' && verb == 'POST') {
      final device = {
        'id': state.nextId++,
        'name': body?['name'],
        'type': body?['type'] ?? 'ps4',
        'online': true,
        'isVirtual': true,
        'hourlyRate': (body?['hourlyRate'] as num?)?.toDouble() ?? 25.0,
        'defaultMinutes': body?['defaultMinutes'] ?? 60,
        'paired': false,
        'session': null,
      };
      state.devices.add(device);
      return device;
    }
    if (path == '/api/devices/pair-found') {
      final device = {
        'id': state.nextId++,
        'name': body?['name'],
        'type': 'ps4',
        'online': true,
        'isVirtual': false,
        'hourlyRate': 25.0,
        'defaultMinutes': 60,
        'paired': true,
        'session': null,
      };
      state.devices.add(device);
      return {'ok': true, 'device': device};
    }
    if (parts.length == 4 && parts[0] == 'api' && parts[1] == 'devices' && verb == 'PUT') {
      final id = int.parse(parts[2]);
      final device = state.devices.firstWhere((d) => d['id'] == id);
      device['name'] = body?['name'] ?? device['name'];
      device['type'] = body?['type'] ?? device['type'];
      device['hourlyRate'] =
          (body?['hourlyRate'] as num?)?.toDouble() ?? device['hourlyRate'];
      device['defaultMinutes'] = body?['defaultMinutes'] ?? device['defaultMinutes'];
      return device;
    }
    if (parts.length == 4 && parts[1] == 'devices' && parts[3] == 'unpair') {
      return {'ok': true};
    }
    if (parts.length == 3 && parts[1] == 'devices' && verb == 'DELETE') {
      final id = int.parse(parts[2]);
      state.devices.removeWhere((d) => d['id'] == id);
      return {'ok': true};
    }
    if (parts.length == 4 && parts[1] == 'devices' && parts[3] == 'session') {
      final id = int.parse(parts[2]);
      final device = state.devices.firstWhere((d) => d['id'] == id);
      final session = {
        'id': state.nextId++,
        'deviceId': id,
        'state': 'running',
        'plannedMinutes': body?['minutes'] ?? 60,
        'remainingSeconds': (body?['minutes'] as int? ?? 60) * 60,
        'rate': (body?['rate'] as num?)?.toDouble() ?? 25.0,
        'timeCharge': 0.0,
        'itemsTotal': 0.0,
        'total': 0.0,
        'items': <Map<String, dynamic>>[],
      };
      device['session'] = session;
      return session;
    }

    // sessions
    if (parts.length == 3 && parts[1] == 'sessions' && verb == 'GET') {
      final id = int.parse(parts[2]);
      final session = state.findSession(id);
      if (session == null) throw const ApiError(404, 'الجلسة مش موجودة');
      return session;
    }
    if (parts.length == 4 && parts[1] == 'sessions') {
      final id = int.parse(parts[2]);
      final session = state.findSession(id);
      if (session == null) throw const ApiError(404, 'الجلسة مش موجودة');
      switch (parts[3]) {
        case 'pause':
          session['state'] = 'paused';
          return session;
        case 'resume':
          session['state'] = 'running';
          return session;
        case 'extend':
          final minutes = body?['minutes'] as int? ?? 15;
          session['plannedMinutes'] =
              (session['plannedMinutes'] as int) + minutes;
          session['remainingSeconds'] =
              (session['remainingSeconds'] as int) + minutes * 60;
          return session;
        case 'rate':
          // Mirror the response shape; actual accrued-charge logic is tested by the backend.
          session['rate'] = (body?['hourlyRate'] as num).toDouble();
          session['playLabel'] = body?['playLabel'];
          return session;
        case 'transfer':
          final source = state.deviceOfSession(id);
          final target = state.devices.firstWhere((d) => d['id'] == body?['targetDeviceId']);
          if (target['session'] != null || target['online'] != true) {
            throw const ApiError(409, 'الجهاز الجديد مش متاح');
          }
          source['session'] = null;
          target['session'] = session;
          session['deviceId'] = target['id'];
          return session;
        case 'items':
          final menuId = body?['menuItemId'] as int;
          final item = state.menu.firstWhere((m) => m['id'] == menuId);
          final items = session['items'] as List;
          Map? existing;
          for (final row in items) {
            if ((row as Map)['menuItemId'] == menuId) existing = row;
          }
          if (existing != null) {
            existing['qty'] = (existing['qty'] as int) + 1;
            existing['total'] =
                (existing['unitPrice'] as num) * (existing['qty'] as int);
          } else {
            items.add(<String, dynamic>{
              'id': state.nextId++,
              'menuItemId': menuId,
              'name': item['name'],
              'qty': 1,
              'unitPrice': item['price'],
              'total': item['price'],
            });
          }
          item['stock'] = (item['stock'] as int) - 1;
          var sum = 0.0;
          for (final row in items) {
            sum += ((row as Map)['total'] as num).toDouble();
          }
          session['itemsTotal'] = sum;
          return session;
        case 'close':
          final invoice = {
            'id': state.nextId++,
            'number': 'INV-${state.nextId}',
            'total': session['total'],
            'lines': [
              {
                'description': 'وقت لعب',
                'total': session['timeCharge'],
              },
              for (final item in (session['items'] as List).cast<Map>())
                {'description': item['name'], 'total': item['total']},
            ],
          };
          final device = state.deviceOfSession(id);
          device['session'] = null;
          state.invoices.insert(0, invoice);
          return invoice;
      }
    }
    if (parts.length == 5 && parts[1] == 'sessions' && parts[3] == 'items') {
      final id = int.parse(parts[2]);
      final itemId = int.parse(parts[4]);
      final session = state.findSession(id)!;
      final items = (session['items'] as List).cast<Map<String, dynamic>>();
      items.removeWhere((i) => i['id'] == itemId);
      session['itemsTotal'] = items.fold<num>(
        0,
        (sum, i) => sum + (i['total'] as num),
      );
      return session;
    }

    // menu
    if (path == '/api/menu' && verb == 'GET') return state.menu;
    if (path == '/api/menu' && verb == 'POST') {
      final item = {
        'id': state.nextId++,
        'name': body?['name'],
        'price': (body?['price'] as num?)?.toDouble() ?? 0.0,
        'stock': body?['stock'] ?? 0,
        'low': ((body?['stock'] as int?) ?? 0) <= 5,
      };
      state.menu.add(item);
      return item;
    }
    if (parts.length == 3 && parts[1] == 'menu' && verb == 'PUT') {
      final id = int.parse(parts[2]);
      final item = state.menu.firstWhere((m) => m['id'] == id);
      item['price'] = (body?['price'] as num?)?.toDouble() ?? item['price'];
      item['stock'] = body?['stock'] ?? item['stock'];
      item['low'] = (item['stock'] as int) <= 5;
      return item;
    }
    if (parts.length == 3 && parts[1] == 'menu' && verb == 'DELETE') {
      final id = int.parse(parts[2]);
      state.menu.removeWhere((m) => m['id'] == id);
      return {'ok': true};
    }

    // users and code
    if (path == '/api/users' && verb == 'GET') return state.users;
    if (path == '/api/users' && verb == 'POST') {
      final user = {
        'id': state.nextId++,
        'username': body?['username'],
        'fullName': body?['fullName'],
        'role': body?['role'] ?? 'cashier',
        'active': true,
      };
      state.users.add(user);
      return user;
    }
    if (parts.length == 3 && parts[1] == 'users' && verb == 'PUT') {
      final id = int.parse(parts[2]);
      final user = state.users.firstWhere((u) => u['id'] == id);
      user['fullName'] = body?['fullName'] ?? user['fullName'];
      user['active'] = body?['active'] ?? user['active'];
      return user;
    }
    if (path == '/api/shop/code') return {'code': state.code};
    if (path == '/api/shop/code/regenerate') {
      state.code = 'NEW${state.nextId++}';
      return {'code': state.code};
    }

    // settings
    if (path == '/api/settings' && verb == 'GET') return state.settings;
    if (path == '/api/settings' && verb == 'PUT') {
      state.settings = {...state.settings, ...?body};
      return {'ok': true};
    }

    // alarms
    if (path.startsWith('/api/alarms') && verb == 'GET') return state.alarms;
    if (parts.length == 4 && parts[1] == 'alarms') {
      final id = int.parse(parts[2]);
      state.alarms.removeWhere((a) => a['id'] == id);
      return {'ok': true};
    }

    // license
    if (path == '/api/license/redeem') {
      state.shop = {
        ...state.shop,
        'plan': 'monthly',
        'expiresAt': '2027-03-01T00:00:00Z',
        'expired': false,
        'daysLeft': 90,
      };
      return {'ok': true, 'plan': 'monthly', 'days': 30};
    }

    // stock
    if (path == '/api/stock/suppliers' && verb == 'GET') return state.suppliers;
    if (path == '/api/stock/suppliers' && verb == 'POST') {
      final item = {
        'id': state.nextId++,
        'name': body?['name'] ?? 'مورد',
        'phone': body?['phone'] ?? '',
        'notes': body?['notes'] ?? '',
        'active': true,
      };
      state.suppliers.add(item);
      return item;
    }
    if (parts.length == 4 && parts[1] == 'stock' && parts[2] == 'suppliers' && verb == 'PUT') {
      final id = int.parse(parts[3]);
      final item = state.suppliers.firstWhere((s) => s['id'] == id);
      item['name'] = body?['name'] ?? item['name'];
      item['phone'] = body?['phone'] ?? item['phone'];
      item['notes'] = body?['notes'] ?? item['notes'];
      return {'ok': true};
    }
    if (path == '/api/stock/purchases' && verb == 'GET') return state.purchases;
    if (path == '/api/stock/purchases' && verb == 'POST') {
      final lines = (body?['lines'] as List? ?? const [])
          .cast<Map<String, dynamic>>();
      var total = 0.0;
      for (final line in lines) {
        final id = line['menuItemId'] as int;
        final qty = (line['qty'] as num).toInt();
        final cost = (line['unitCost'] as num).toDouble();
        total += qty * cost;
        final item = state.menu.firstWhere((m) => m['id'] == id);
        item['stock'] = (item['stock'] as num).toInt() + qty;
        state.moves.insert(0, {
          'id': state.nextId++,
          'menuItemId': id,
          'name': item['name'],
          'kind': 'purchase',
          'qty': qty,
          'unitCost': cost,
          'note': body?['supplierId'] == null ? 'مورد نقدي' : 'شركة المشروبات',
          'at': '2026-12-12 10:00',
          'by': 'أمير',
        });
      }
      final paid = (body?['paid'] as num?)?.toDouble() ?? total;
      final purchase = {
        'id': state.nextId++,
        'supplierId': body?['supplierId'],
        'supplier': body?['supplierId'] == null ? 'مورد نقدي' : 'شركة المشروبات',
        'invoiceNo': body?['invoiceNo'] ?? '',
        'total': total,
        'paid': paid,
        'due': total - paid,
        'note': body?['note'] ?? '',
        'at': '2026-12-12 10:00',
        'by': 'أمير',
        'lines': [
          for (final line in lines)
            {
              'menuItemId': line['menuItemId'],
              'name': state.menu.firstWhere((m) => m['id'] == line['menuItemId'])['name'],
              'qty': line['qty'],
              'unitCost': line['unitCost'],
              'total': (line['qty'] as num).toDouble() * (line['unitCost'] as num).toDouble(),
            },
        ],
      };
      state.purchases.insert(0, purchase);
      return {'ok': true, 'id': purchase['id'], 'total': total};
    }
    if (path == '/api/stock/returns' && verb == 'POST') {
      final id = body?['menuItemId'] as int;
      final qty = (body?['qty'] as num).toInt();
      final item = state.menu.firstWhere((m) => m['id'] == id);
      item['stock'] = ((item['stock'] as num).toInt() - qty).clamp(0, 99999);
      state.moves.insert(0, {
        'id': state.nextId++,
        'menuItemId': id,
        'name': item['name'],
        'kind': 'return',
        'qty': -qty,
        'unitCost': 0.0,
        'note': body?['reason'] ?? 'مرتجع',
        'at': '2026-12-12 10:00',
        'by': 'أمير',
      });
      return {'ok': true, 'stock': item['stock']};
    }
    if (path == '/api/stock/takes' && verb == 'GET') return const [];
    if (path == '/api/stock/takes' && verb == 'POST') {
      final lines = (body?['lines'] as List? ?? const [])
          .cast<Map<String, dynamic>>();
      for (final line in lines) {
        final id = line['menuItemId'] as int;
        final counted = (line['countedQty'] as num).toInt();
        final item = state.menu.firstWhere((m) => m['id'] == id);
        final before = (item['stock'] as num).toInt();
        item['stock'] = counted;
        state.moves.insert(0, {
          'id': state.nextId++,
          'menuItemId': id,
          'name': item['name'],
          'kind': 'stocktake',
          'qty': counted - before,
          'unitCost': 0.0,
          'note': body?['note'] ?? '',
          'at': '2026-12-12 10:00',
          'by': 'أمير',
        });
      }
      return {'ok': true, 'changed': lines.length};
    }
    if (path == '/api/stock/moves' && verb == 'GET') return state.moves;
    if (path == '/api/stock/low' && verb == 'GET') {
      final low = state.menu.where((m) => m['low'] == true).toList();
      return {
        'count': low.length,
        'outOfStock': low.where((m) => (m['stock'] as num) <= 0).length,
        'items': low,
      };
    }

    // reports
    if (path == '/api/reports/summary') return state.summary();
    if (path.startsWith('/api/invoices')) return state.invoices;

    throw ApiError(404, 'Fixture not available: $verb $path');
  }
}
