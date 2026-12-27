import 'package:cybertime_app/core/api.dart';
import 'package:cybertime_app/core/offline_queue.dart';
import 'package:cybertime_app/core/sync_controller.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

/// Records every request it receives so we can assert what actually reached the
/// "server", including the requestId the queue injects for idempotent replay.
class _CapturingApi extends ShopApi {
  _CapturingApi({this.online = true})
      : super(Uri.parse('https://x.invalid'));
  bool online;
  final List<Map<String, dynamic>> calls = [];
  @override
  Future<dynamic> request(String path,
      {Map<String, dynamic>? body,
      String? method,
      Duration timeout = const Duration(seconds: 10)}) async {
    if (!online) throw const ApiError(0, 'offline');
    calls.add({'path': path, 'requestId': body?['requestId'], 'body': body});
    return {'ok': true};
  }
}

void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  test('pending ops survive an app restart and then replay', () async {
    // Session A: the app is open, the local server is unreachable, the cashier
    // starts a session and records a sale. Both are queued to disk.
    final a = SyncController();
    await a.mutate(_CapturingApi(online: false),
        '/api/devices/5/session', body: {'minutes': 60}, label: 'بدء جلسة');
    await a.mutate(_CapturingApi(online: false),
        '/api/cafe/orders', body: {'itemId': 2, 'qty': 1}, label: 'بيع');
    expect(a.pending.value, 2);

    // App is killed and reopened: a brand-new controller on the same storage.
    final b = SyncController();
    await b.refreshCounts();
    expect(b.pending.value, 2, reason: 'queued ops must survive a restart');

    // Server is back → replay. Both ops reach it, in order.
    final api = _CapturingApi(online: true);
    final sent = await b.sync(api);
    expect(sent, 2);
    expect(b.pending.value, 0);
    expect(api.calls.map((c) => c['path']),
        ['/api/devices/5/session', '/api/cafe/orders']);
  });

  test('replay never loses or duplicates an op (stable unique requestId)',
      () async {
    final c = SyncController();
    final off = _CapturingApi(online: false);
    for (final p in ['/api/a', '/api/b', '/api/c']) {
      await c.mutate(off, p, body: {'x': 1});
    }
    expect(c.pending.value, 3);

    final api = _CapturingApi(online: true);
    expect(await c.sync(api), 3, reason: 'all three sent, none lost');

    // A second sync must send nothing — the queue is empty, so the server never
    // sees a duplicate even if the client retries.
    expect(await c.sync(api), 0);
    expect(api.calls.length, 3, reason: 'exactly three reached the server');

    final ids =
        api.calls.map((c) => c['requestId'] as String?).toList();
    expect(ids.every((id) => id != null && id.isNotEmpty), true,
        reason: 'every replayed op carries a requestId for server idempotency');
    expect(ids.toSet().length, 3, reason: 'requestIds are unique per op');
  });

  test('a queued op keeps its requestId even across a restart before replay',
      () async {
    final a = SyncController();
    await a.mutate(_CapturingApi(online: false), '/api/session/5/extend',
        body: {'minutes': 15});
    final idBefore = (await OfflineQueue().load()).single.requestId;

    // restart
    final b = SyncController();
    await b.refreshCounts();
    final api = _CapturingApi(online: true);
    await b.sync(api);

    expect(api.calls.single['requestId'], idBefore,
        reason: 'the id the server dedupes on is stable across a restart');
  });
}
