import 'package:cybertime_app/core/api.dart';
import 'package:cybertime_app/core/sync_cache.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

class PageApi extends ShopApi {
  PageApi({this.failSecond = false})
      : super(Uri.parse('https://fixture.invalid'));
  final bool failSecond;
  final List<Uri> requests = [];

  @override
  Future<dynamic> request(
    String path, {
    Map<String, dynamic>? body,
    String? method,
    Duration timeout = const Duration(seconds: 10),
  }) async {
    final uri = Uri.parse(path);
    requests.add(uri);
    final first = uri.queryParameters['afterId'] == '0';
    if (!first && failSecond) throw const ApiError(503, 'test interruption');
    if (!first) expect(uri.queryParameters['until'], '1000');
    return {
      'ok': true, 'until': 1000, 'cursor': first ? 0 : 1000,
      'nextAfterId': first ? 2 : null,
      'menu': [
        {'id': first ? 1 : 2, 'name': first ? 'Water' : 'Tea'},
      ],
      'devices': [{'id': 10, 'name': 'PS4'}],
      'customers': [],
      'settings': [],
    };
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const storage = FlutterSecureStorage();
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));
  test('all pages committed together and storage scoped to account', () async {
    final cache = SyncCache(storage, scope: 'a');
    final api = PageApi();
    expect(await cache.pull(api), isTrue);
    expect(cache.cursor, 1000);
    expect(cache.menuList.map((m) => m['id']), unorderedEquals([1, 2]));
    expect(api.requests.length, 2);
    final restored = SyncCache(storage, scope: 'a');
    await restored.load();
    expect(restored.cursor, 1000);
    expect(restored.menuList.length, 2);
    final other = SyncCache(storage, scope: 'b');
    await other.load();
    expect(other.cursor, 0);
    expect(other.menuList, isEmpty);
    await cache.clear();
    final cleared = SyncCache(storage, scope: 'a');
    await cleared.load();
    expect(cleared.menuList, isEmpty);
  });
  test('failed later page cannot advance cursor or publish partial data', () async {
    final cache = SyncCache(storage, scope: 'failure');
    expect(await cache.pull(PageApi(failSecond: true)), isFalse);
    expect(cache.cursor, 0);
    expect(cache.menuList, isEmpty);
    expect(await cache.pull(PageApi()), isTrue);
    expect(cache.menuList.length, 2);
  });
}
