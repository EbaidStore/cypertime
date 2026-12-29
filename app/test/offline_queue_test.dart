import 'package:cybertime_app/core/api.dart';
import 'package:cybertime_app/core/offline_queue.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeApi extends ShopApi {
  _FakeApi({required this.online, this.rejectPath}) : super(Uri.parse('https://x.invalid'));
  bool online;
  String? rejectPath;
  final List<Map<String, dynamic>> sent = [];
  @override
  Future<dynamic> request(String path,
      {Map<String, dynamic>? body, String? method, Duration timeout = const Duration(seconds: 10)}) async {
    if (!online) throw const ApiError(0, 'offline');
    sent.add({'path': path, 'body': body, 'method': method});
    if (rejectPath != null && path == rejectPath) throw const ApiError(409, 'conflict');
    return {'ok': true};
  }
}

void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  test('RC5 queue is scoped by server, shop and user; legacy entries stay separate', () async {
    final a=OfflineQueue(scope:'https://server:1:12');
    final b=OfflineQueue(scope:'https://server:1:13');
    final legacy=OfflineQueue();
    await a.enqueue('/api/sessions/5/items',body:{'menuItemId':1,'qty':1});
    await legacy.enqueue('/api/sessions/5/items',body:{'menuItemId':2,'qty':1});
    expect(await a.pending(),1);
    expect(await b.pending(),0);
    final api=_FakeApi(online:true);
    expect(await b.flush(api),0);
    expect(await a.flush(api),1);
    expect(await legacy.pending(),1);
  });

  test('enqueue persists and stamps a valid GUID requestId', () async {
    final q = OfflineQueue();
    final op = await q.enqueue('/api/sessions/5/extend', body: {'minutes': 15}, label: 'تمديد');
    expect(await q.pending(), 1);
    expect(
      RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$').hasMatch(op.requestId),
      isTrue,
    );
    expect(await OfflineQueue().pending(), 1, reason: 'survives a fresh instance (persistent)');
  });

  test('offline flush keeps the queue; online flush replays in order with requestId', () async {
    final q = OfflineQueue();
    await q.enqueue('/api/sessions/5/extend', body: {'minutes': 15});
    await q.enqueue('/api/sessions/5/close', body: {'paymentMethod': 'cash'});
    expect(await q.flush(_FakeApi(online: false)), 0);
    expect(await q.pending(), 2);
    final online = _FakeApi(online: true);
    expect(await q.flush(online), 2);
    expect(await q.pending(), 0);
    expect(online.sent.map((e) => e['path']).toList(), ['/api/sessions/5/extend', '/api/sessions/5/close']);
    expect((online.sent[0]['body'] as Map)['requestId'], isNotNull);
  });

  test('server conflict dead-letters the op without blocking the queue', () async {
    final q = OfflineQueue();
    await q.enqueue('/api/a');
    await q.enqueue('/api/bad');
    await q.enqueue('/api/c');
    final sent = await q.flush(_FakeApi(online: true, rejectPath: '/api/bad'));
    expect(sent, 3);
    expect(await q.pending(), 0);
    final dead = await q.deadLetters();
    expect(dead.length, 1);
    expect(dead.first.path, '/api/bad');
  });

  test('a queued op keeps the SAME requestId across reloads (replay-safe)', () async {
    final q = OfflineQueue();
    final op = await q.enqueue('/api/sessions/5/extend', body: {'minutes': 15});
    expect((await OfflineQueue().load()).first.requestId, op.requestId);
  });
}
