import 'package:cybertime_app/core/api.dart';
import 'package:cybertime_app/core/sync_controller.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeApi extends ShopApi {
  _FakeApi({required this.online, this.rejectPath}) : super(Uri.parse('https://x.invalid'));
  final bool online;
  final String? rejectPath;
  String? requestId;
  @override
  Future<dynamic> request(String path,
      {Map<String, dynamic>? body, String? method, Duration timeout = const Duration(seconds: 10)}) async {
    requestId = body?['requestId'] as String?;
    if (!online) throw const ApiError(0, 'offline');
    if (rejectPath != null && path == rejectPath) throw const ApiError(409, 'conflict');
    return {'ok': true};
  }
}

void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  test('online mutate returns the result and stays online', () async {
    final c = SyncController();
    final r = await c.mutate(_FakeApi(online: true), '/api/x', body: {'a': 1});
    expect((r as Map)['ok'], true);
    expect(c.online.value, true);
    expect(c.pending.value, 0);
  });

  test('offline mutate queues the op and flips the banner to offline', () async {
    final c = SyncController();
    final r = await c.mutate(_FakeApi(online: false), '/api/x', body: {'a': 1}, label: 'بدء جلسة');
    expect((r as Map)['queued'], true);
    expect(c.online.value, false);
    expect(c.pending.value, 1);
  });

  test('timeout retry uses the same requestId', () async {
    final c = SyncController();
    final failing = _FakeApi(online: false);
    await c.mutate(failing, '/api/sessions/1/items', body: {'qty': 1});
    final queued = (await c.queue.load()).single;
    expect(failing.requestId, queued.requestId);
    final live = _FakeApi(online: true);
    await c.sync(live);
    expect(live.requestId, queued.requestId);
  });

  test('sync replays queued ops when the network returns', () async {
    final c = SyncController();
    await c.mutate(_FakeApi(online: false), '/api/x');
    await c.mutate(_FakeApi(online: false), '/api/y');
    expect(c.pending.value, 2);
    expect(await c.sync(_FakeApi(online: true)), 2);
    expect(c.pending.value, 0);
    expect(c.online.value, true);
  });

  test('a server rejection surfaces as a failed op, not a lost one', () async {
    final c = SyncController();
    await c.mutate(_FakeApi(online: false), '/api/bad');
    await c.sync(_FakeApi(online: true, rejectPath: '/api/bad'));
    expect(c.failed.value, 1);
    expect(c.pending.value, 0);
  });
}
