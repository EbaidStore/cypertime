import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'api.dart';

/// A mutating operation (start/close/extend/cafe/stock/…) captured while the shop
/// was offline, so it is never lost and can be replayed when the network returns.
/// Every op carries a stable [requestId]; the server deduplicates replays by it, so
/// re-sending the same op never applies a second financial or physical effect.
class QueuedOp {
  QueuedOp({
    required this.requestId,
    required this.path,
    required this.method,
    required this.ts,
    this.body,
    this.label,
  });

  final String requestId;
  final String path;
  final String method;
  final int ts;
  final Map<String, dynamic>? body;
  final String? label; // human-readable, for a "pending sync" list in the UI

  Map<String, dynamic> toJson() => {
    'requestId': requestId,
    'path': path,
    'method': method,
    'ts': ts,
    if (body != null) 'body': body,
    if (label != null) 'label': label,
  };

  factory QueuedOp.fromJson(Map<String, dynamic> j) => QueuedOp(
    requestId: j['requestId'] as String,
    path: j['path'] as String,
    method: (j['method'] as String?) ?? 'POST',
    ts: (j['ts'] as num?)?.toInt() ?? 0,
    body: (j['body'] as Map?)?.cast<String, dynamic>(),
    label: j['label'] as String?,
  );
}

/// Persistent, ordered, replay-safe offline queue backed by flutter_secure_storage.
class OfflineQueue {
  OfflineQueue({FlutterSecureStorage? storage, Random? random, String? scope})
    : _s = storage ?? const FlutterSecureStorage(),
      _rnd = random ?? Random.secure(),
      _suffix = scope == null ? "" : ":" + base64Url.encode(utf8.encode(scope));

  static const queueKey = 'cybertime-offline-queue-v1';
  static const deadKey = 'cybertime-offline-dead-v1';

  final String _suffix;
  String get _queueKey => queueKey + _suffix;
  String get _deadKey => deadKey + _suffix;
  final FlutterSecureStorage _s;
  final Random _rnd;
  // Instances for the same account can overlap during a rapid logout/login.
  static final _writers = <String, Future<void>>{};

  Future<T> _serial<T>(Future<T> Function() work) {
    final previous = _writers[_queueKey] ?? Future<void>.value();
    final result = previous.then((_) => work());
    final tail = result.then<void>(
      (_) {},
      onError: (Object _, StackTrace __) {},
    );
    _writers[_queueKey] = tail;
    unawaited(
      tail.then((_) {
        if (identical(_writers[_queueKey], tail)) _writers.remove(_queueKey);
      }),
    );
    return result;
  }

  // RFC-4122 v4 GUID, formatted so the .NET server's Guid.TryParse accepts it.
  String newRequestId() {
    final b = List<int>.generate(16, (_) => _rnd.nextInt(256));
    b[6] = (b[6] & 0x0f) | 0x40; // version 4
    b[8] = (b[8] & 0x3f) | 0x80; // variant
    String h(int i) => b[i].toRadixString(16).padLeft(2, '0');
    final s = List.generate(16, h).join();
    return '${s.substring(0, 8)}-${s.substring(8, 12)}-${s.substring(12, 16)}-${s.substring(16, 20)}-${s.substring(20)}';
  }

  Future<List<QueuedOp>> _read(String key) async {
    final raw = await _s.read(key: key);
    if (raw == null || raw.isEmpty) return [];
    try {
      final list = (jsonDecode(raw) as List).cast<Map<String, dynamic>>();
      return list.map(QueuedOp.fromJson).toList();
    } catch (_) {
      // Never overwrite a corrupt ledger with an empty queue.
      throw const FormatException(
        'تعذرت قراءة الطلبات المحلية. احفظ نسخة من بيانات التطبيق وراجع الدعم.',
      );
    }
  }

  Future<void> _write(String key, List<QueuedOp> ops) => _s.write(
    key: key,
    value: jsonEncode(ops.map((o) => o.toJson()).toList()),
  );

  Future<List<QueuedOp>> load() => _read(_queueKey);
  Future<List<QueuedOp>> deadLetters() => _read(_deadKey);
  Future<int> pending() async => (await load()).length;

  Future<({int waiting, List<QueuedOp> rejected})> forSession(int sessionId) =>
      _serial(() async {
        final path = '/api/sessions/$sessionId/items';
        final waiting = (await load()).where((op) => op.path == path).length;
        final rejected = (await deadLetters())
            .where((op) => op.path == path)
            .toList();
        return (waiting: waiting, rejected: rejected);
      });

  Future<void> acknowledgeFailures(Set<String> reviewed) => _serial(() async {
    final dead = await deadLetters();
    dead.removeWhere((op) => reviewed.contains(op.requestId));
    await _write(_deadKey, dead);
  });

  static bool retryable(int status) =>
      status == 0 ||
      status == 408 ||
      status == 425 ||
      status == 429 ||
      (status >= 500 && status <= 599);

  /// Capture a mutating op for later replay. Returns the op (with its requestId),
  /// so the caller can apply an optimistic local change under the same id.
  Future<QueuedOp> enqueue(
    String path, {
    Map<String, dynamic>? body,
    String method = 'POST',
    String? label,
    String? requestId,
  }) => _serial(() async {
    final op = QueuedOp(
      requestId: requestId ?? newRequestId(),
      path: path,
      method: method,
      ts: DateTime.now().millisecondsSinceEpoch,
      body: body,
      label: label,
    );
    final ops = await load()
      ..add(op);
    await _write(_queueKey, ops);
    return op;
  });

  // Persist the id before contacting the server. A killed client can replay
  // the exact same order when it restarts, even after a lost response.
  Future<dynamic> submitDrink(ShopApi api, QueuedOp op, bool online) =>
      _serial(() async {
        final ops = await load();
        final queued = {'queued': true, 'requestId': op.requestId};
        await _write(_queueKey, [...ops, op]);
        if (!online || ops.isNotEmpty) return queued;
        dynamic reply;
        try {
          reply = await api.request(
            op.path,
            method: op.method,
            body: {...?op.body, 'requestId': op.requestId},
            timeout: api.readTimeout,
          );
          if (reply is! Map || (reply['id'] == null && reply['ok'] != true))
            return queued;
        } on ApiError catch (e) {
          if (retryable(e.status) || e.status == 401) return queued;
          await _write(_queueKey, ops);
          rethrow;
        } catch (_) {
          return queued;
        }
        try {
          await _write(_queueKey, ops);
        } catch (_) {
          return queued;
        }
        return reply;
      });

  Future<void> clear() => _serial(() async {
    await _s.delete(key: _queueKey);
    await _s.delete(key: _deadKey);
  });

  /// Replay queued ops in order against the live API. Stops on the first network
  /// error (still offline) and keeps the rest queued. A definitive server rejection
  /// (non-network error) moves that op to the dead-letter list so one bad op never
  /// blocks the whole queue, and the UI can surface it. Returns how many were sent.
  Future<int> flush(
    ShopApi api, {
    bool Function(QueuedOp)? allowReplay,
  }) => _serial(() async {
    var ops = await load();
    final dead = await deadLetters();
    var sent = 0;
    while (ops.isNotEmpty) {
      final op = ops.first;
      if (allowReplay != null && !allowReplay(op)) {
        if (!dead.any((entry) => entry.requestId == op.requestId)) dead.add(op);
        ops = ops.sublist(1);
        await _write(_deadKey, dead);
        await _write(_queueKey, ops);
        continue;
      }
      try {
        final b = <String, dynamic>{...?op.body, 'requestId': op.requestId};
        final result = await api.request(op.path, body: b, method: op.method);
        if (result is! Map || (result['id'] == null && result['ok'] != true))
          break;
        ops = ops.sublist(1);
        await _write(_queueKey, ops);
        sent++;
      } on ApiError catch (e) {
        if (retryable(e.status) || e.status == 401)
          break; // Preserve order until recovery or reauthentication.
        // Server rejected it for a real reason (conflict/validation): dead-letter it.
        if (!dead.any((entry) => entry.requestId == op.requestId)) dead.add(op);
        ops = ops.sublist(1);
        await _write(_deadKey, dead);
        await _write(_queueKey, ops);
        sent++;
      }
    }
    return sent;
  });
}
