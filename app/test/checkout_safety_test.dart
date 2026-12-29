import 'package:cybertime_app/core/api.dart';
import 'package:cybertime_app/core/offline_queue.dart';
import 'package:cybertime_app/core/sync_controller.dart';
import 'package:cybertime_app/main.dart' show parseMoneyInput;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

class _Server extends ShopApi {
  _Server() : super(Uri.parse('https://example.invalid'));
  int status = 200;
  final ids = <String>[];

  @override
  Future<dynamic> request(String path, {Map<String, dynamic>? body,
      String? method, Duration timeout = const Duration(seconds: 10)}) async {
    ids.add(body!['requestId'] as String);
    if (status != 200) throw ApiError(status, 'fixture');
    return {'ok': true};
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));
  const path = '/api/sessions/7/items';

  test('money parser distinguishes invalid input, zero and valid decimals', () {
    expect(parseMoneyInput('٠'), 0);
    expect(parseMoneyInput(' ١٢٫٥٠ '), 12.5);
    expect(parseMoneyInput('13,25'), 13.25);
    for (final text in ['', '1.555', 'NaN', '1e3', '-1', '12x', '1,000', '10000000.01']) {
      expect(parseMoneyInput(text), isNull, reason: text);
    }
  });

  test('temporary failure preserves request ID through recovery', () async {
    final api = _Server()..status = 503;
    final sync = SyncController();
    addTearDown(sync.dispose);
    final result = await sync.mutate(api, path, body: {'menuItemId': 1, 'qty': 2});
    expect(result['queued'], true);
    for (final code in [0, 408, 425, 429, 500, 502, 503, 504, 401]) {
      api.status = code;
      await sync.sync(api);
      expect(sync.pending.value, 1);
      expect(sync.failed.value, 0);
    }
    api.status = 200;
    await sync.markOnline(api);
    expect(sync.pending.value, 0);
    expect(api.ids.toSet(), {result['requestId']});
  });

  test('parallel queue writers and failure review are session scoped', () async {
    final queue = OfflineQueue();
    final ops = await Future.wait([
      queue.enqueue(path),
      OfflineQueue().enqueue('/api/sessions/70/items'),
    ]);
    expect(await queue.pending(), 2);
    expect((await queue.forSession(7)).waiting, 1);
    await queue.flush(_Server()..status = 409);
    expect((await queue.forSession(7)).rejected.single.requestId, ops.first.requestId);
    await queue.acknowledgeFailures({ops.first.requestId});
    expect((await queue.forSession(7)).rejected, isEmpty);
    expect((await queue.forSession(70)).rejected.single.requestId, ops.last.requestId);
  });

  test('corrupt queue cannot be silently replaced', () async {
    FlutterSecureStorage.setMockInitialValues({OfflineQueue.queueKey: 'bad-json'});
    final sync = SyncController();
    addTearDown(sync.dispose);
    await sync.refreshCounts();
    expect(sync.storageError.value, true);
    await expectLater(sync.queue.enqueue(path), throwsFormatException);
    const storage = FlutterSecureStorage();
    expect(await storage.read(key: OfflineQueue.queueKey), 'bad-json');
  });
}
