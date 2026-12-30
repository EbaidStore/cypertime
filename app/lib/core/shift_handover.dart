import 'api.dart';
import 'sync_controller.dart';
import 'sync_cache.dart';
import 'offline_queue.dart';

/// One existing server per shop. A local API response never acknowledges cloud replication.
class ShiftHandover {
  ShiftHandover({
    required this.api,
    required this.sync,
    required this.cache,
    required this.shopId,
    required this.userId,
    required this.isCurrent,
    required this.onCommitted,
  });
  final ShopApi api;
  final SyncController sync;
  final SyncCache cache;
  final int shopId, userId;
  final bool Function() isCurrent;
  final void Function() onCommitted;
  int? lastShift;
  DateTime? lastSync;
  int activeSessions = 0;
  Map? _checkedShift;
  String? _actor;

  bool _receiptMatches(Map receipt, Map body) {
    final sent = body['counts'], recorded = receipt['counts'];
    if (sent is! List || recorded is! List || recorded.length != sent.length)
      return false;
    if (_actor != null && receipt['closedBy'] != _actor) return false;
    final checklist = _checkedShift?['counts'];
    if (sent.isEmpty) return true;
    if (checklist is! List || checklist.length != sent.length) return false;
    for (final item in checklist.whereType<Map>()) {
      final value = sent
          .whereType<Map>()
          .where((r) => r['id'] == item['id'])
          .singleOrNull;
      final saved = recorded
          .whereType<Map>()
          .where((r) => r['name'] == item['name'] && r['kind'] == item['kind'])
          .singleOrNull;
      if (value == null ||
          saved == null ||
          value['actual'] != saved['actual'] ||
          value['expected'] != saved['expected'])
        return false;
    }
    return checklist.every((v) => v is Map);
  }

  void _check() {
    if (!isCurrent())
      throw const ApiError(409, 'الحساب اتغيّر. ارجع لشاشة الأجهزة.');
  }

  Future<void> _clean() async {
    _check();
    await sync.refreshCounts();
    _check();
    if (sync.storageError.value)
      throw const ApiError(409, 'تعذرت قراءة الطلبات المحفوظة. التسليم متوقف.');
    if (sync.pending.value > 0)
      throw const ApiError(
        409,
        'فيه طلبات لسه ما وصلتش. راجع الاتصال وجرب المزامنة تاني.',
      );
    if (sync.failed.value > 0)
      throw const ApiError(409, 'راجع الطلبات المرفوضة وسوّيها قبل التسليم.');
  }

  // Every open/close performs a fresh exchange, even after a successful manual sync.
  Future<void> _exchange(int? id) async {
    _check();
    lastSync = null;
    lastShift = null;
    final me = await api.request('/api/auth/me', timeout: api.readTimeout);
    _check();
    if (me is! Map ||
        me['shop']?['id'] != shopId ||
        me['user']?['id'] != userId) {
      throw const ApiError(
        409,
        'بيانات المحل أو الموظف مختلفة. راجع حسابك قبل التسليم.',
      );
    }
    await sync.sync(api);
    if (sync.storageError.value)
      throw const ApiError(409, 'تعذرت مراجعة الطلبات المحفوظة.');
    await _clean();
    final user = me['user'] as Map;
    _actor = user['fullName'] as String?;
    final sessions =
        user['role'] == 'owner' ||
        (user['permissions'] as List?)?.contains('sessions') == true;
    if (sessions) {
      if (!await cache.freshPull(api)) {
        throw const ApiError(
          503,
          'تحديث بيانات المحل ما اكتملش. اتأكد من الاتصال وجرب تاني.',
        );
      }
      activeSessions = cache.deviceList
          .where((d) => d['session'] != null)
          .length;
    } else {
      // A limited cashier can have invoice access only.
      final rows = await api.request('/api/shifts', timeout: api.readTimeout);
      if (rows is! List) throw const ApiError(503, 'تعذر تأكيد الورديات.');
      activeSessions = 0;
    }
    if (id != null) {
      final details = await api.request(
        '/api/shifts/$id',
        timeout: api.readTimeout,
      );
      _checkedShift = details is Map ? details : null;
      if (details is! Map ||
          details['id'] != id ||
          !details.containsKey('closedAt') ||
          details['closedAt'] != null) {
        throw const ApiError(
          409,
          'الوردية مش مفتوحة. حدّث القائمة وراجع الحالة.',
        );
      }
    }
    await _clean();
    lastSync = DateTime.now();
    lastShift = id;
    sync.online.value = true;
  }

  Future<void> synchronize(int id) => sync.atShiftBoundary(() => _exchange(id));

  Future<int> open(num cash) => sync.atShiftBoundary(() async {
    await _exchange(null);
    final res = await api.request(
      '/api/shifts/open',
      body: {'openingCash': cash},
    );
    if (res is! Map || res['id'] is! int) {
      throw const ApiError(
        503,
        'الفتح غير مؤكد. راجع قائمة الورديات قبل التكرار.',
      );
    }
    final id = res['id'] as int;
    if (isCurrent()) {
      lastShift = id;
      onCommitted();
    }
    return id;
  });

  Future<void> close(int id, Map<String, dynamic> body) =>
      sync.atShiftBoundary(() async {
        await _exchange(id);
        final path = '/api/shifts/$id';
        try {
          final result = await api.request('$path/close', body: body);
          if (result is! Map || result['ok'] != true)
            throw const FormatException();
        } catch (e) {
          if (e is ApiError && !OfflineQueue.retryable(e.status)) rethrow;
          // A timeout may mean the response, rather than the write, was lost.
          // Never repeat a cash-drawer write on our own.
          _check();
          Map? receipt;
          try {
            final state = await api.request(path, timeout: api.readTimeout);
            if (state is Map) receipt = state;
          } catch (_) {}
          if (receipt == null ||
              receipt['id'] != id ||
              receipt['closedAt'] == null ||
              !_receiptMatches(receipt, body) ||
              receipt['actualCash'] != body['actualCash'] ||
              receipt['expectedCashPiastres'] != body['expectedCashPiastres'] ||
              (receipt['closeNote'] ?? '') != (body['note'] ?? '')) {
            throw const ApiError(
              503,
              'التسليم غير مؤكد. حدّث الوردية وراجع حالة الإقفال قبل إعادة المحاولة.',
            );
          }
        }
        if (isCurrent()) onCommitted();
      });
}
