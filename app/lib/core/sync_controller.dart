import 'package:flutter/foundation.dart';

import 'api.dart';
import 'offline_queue.dart';

/// Single source of truth for offline/online state and the offline queue, so every
/// Flutter screen can (a) route mutations through one place that queues them when the
/// network is down, and (b) show a live banner with connectivity + how many operations
/// are waiting to sync or have failed. The UI listens to the ValueNotifiers below.
class SyncController {
  SyncController({OfflineQueue? queue, this.allowReplay})
    : queue = queue ?? OfflineQueue();
  final bool Function(QueuedOp)? allowReplay;

  final OfflineQueue queue;

  final ValueNotifier<bool> online = ValueNotifier<bool>(true);
  final ValueNotifier<int> pending = ValueNotifier<int>(0);
  final ValueNotifier<int> failed = ValueNotifier<int>(0);

  final ValueNotifier<bool> storageError = ValueNotifier<bool>(false);
  bool _disposed = false;
  int _inFlight = 0;
  bool _handover = false;

  Future<T> atShiftBoundary<T>(Future<T> Function() operation) async {
    if (_disposed || _handover || _inFlight != 0) {
      throw const ApiError(409, 'استنى لما العملية الحالية تخلص وجرب تاني.');
    }
    _handover = true;
    try {
      return await operation();
    } finally {
      _handover = false;
    }
  }

  Future<void> refreshCounts() async {
    try {
      final waiting = await queue.pending();
      final errors = (await queue.deadLetters()).length;
      if (_disposed) return;
      pending.value = waiting;
      failed.value = errors;
      storageError.value = false;
    } catch (_) {
      if (!_disposed) storageError.value = true;
    }
  }

  /// Only replay-safe actions may opt into queuing on a transient failure.
  /// Preserve the first request ID even if the server committed before a timeout.
  Future<dynamic> mutate(
    ShopApi api,
    String path, {
    Map<String, dynamic>? body,
    String? method,
    String? label,
    bool queueWhenOffline = true,
  }) async {
    if (_disposed || _handover)
      throw const ApiError(409, 'جاري تسليم الوردية. استنى لحظة.');
    _inFlight++;
    try {
      return await _send(api, path, body, method, label, queueWhenOffline);
    } finally {
      _inFlight--;
    }
  }

  Future<dynamic> _send(
    ShopApi api,
    String path,
    Map<String, dynamic>? body,
    String? method,
    String? label,
    bool queueWhenOffline,
  ) async {
    final verb = method ?? (body == null ? 'GET' : 'POST');
    final requestId = queueWhenOffline ? queue.newRequestId() : null;
    final payload = requestId == null
        ? body
        : <String, dynamic>{...?body, 'requestId': requestId};
    if (requestId != null &&
        verb == 'POST' &&
        RegExp(r'^/api/sessions/\d+/items$').hasMatch(path)) {
      final op = QueuedOp(
        requestId: requestId,
        path: path,
        method: verb,
        ts: DateTime.now().millisecondsSinceEpoch,
        body: body,
        label: label,
      );
      try {
        final result = await queue.submitDrink(api, op, online.value);
        if (result['queued'] == true) markOffline();
        return result;
      } on ApiError {
        rethrow;
      } catch (_) {
        throw const ApiError(
          409,
          'تعذر التأكد من حفظ الطلب. راجع الفاتورة والطلبات المعلقة قبل تكراره.',
        );
      } finally {
        await refreshCounts();
      }
    }
    try {
      final result = await api.request(
        path,
        body: payload,
        method: verb,
        timeout: queueWhenOffline
            ? api.readTimeout
            : const Duration(seconds: 30),
      );
      if (!_disposed) online.value = true;
      return result;
    } on ApiError catch (e) {
      if (OfflineQueue.retryable(e.status)) markOffline();
      if (OfflineQueue.retryable(e.status) && queueWhenOffline) {
        final op = await queue.enqueue(
          path,
          body: body,
          method: verb,
          label: label,
          requestId: requestId,
        );
        await refreshCounts();
        return {'queued': true, 'requestId': op.requestId};
      }
      rethrow;
    }
  }

  /// Replay everything the queue holds. Call when connectivity returns (e.g. after a
  /// successful read, or on a timer). Updates the counts and the online flag.
  Future<int> sync(ShopApi api) async {
    try {
      final sent = await queue.flush(api, allowReplay: allowReplay);
      await refreshCounts();
      if (!_disposed && sent > 0 && pending.value == 0) online.value = true;
      return sent;
    } catch (_) {
      if (!_disposed) storageError.value = true;
      return 0;
    }
  }

  /// A request that succeeded elsewhere (e.g. the periodic refresh) proves we're online:
  /// let the controller know so it can flip the banner and drain the queue.
  Future<void> markOnline(ShopApi api) async {
    if (_disposed) return;
    online.value = true;
    await refreshCounts();
    if (!_disposed && !_handover && pending.value > 0 && !storageError.value)
      await sync(api);
  }

  void markOffline() {
    if (!_disposed) online.value = false;
  }

  void dispose() {
    _disposed = true;
    storageError.dispose();
    online.dispose();
    pending.dispose();
    failed.dispose();
  }
}
