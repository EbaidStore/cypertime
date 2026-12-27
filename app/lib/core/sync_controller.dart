import 'package:flutter/foundation.dart';

import 'api.dart';
import 'offline_queue.dart';

/// Single source of truth for offline/online state and the offline queue, so every
/// Flutter screen can (a) route mutations through one place that queues them when the
/// network is down, and (b) show a live banner with connectivity + how many operations
/// are waiting to sync or have failed. The UI listens to the ValueNotifiers below.
class SyncController {
  SyncController({OfflineQueue? queue, this.allowReplay}) : queue = queue ?? OfflineQueue();
  final bool Function(QueuedOp)? allowReplay;

  final OfflineQueue queue;

  final ValueNotifier<bool> online = ValueNotifier<bool>(true);
  final ValueNotifier<int> pending = ValueNotifier<int>(0);
  final ValueNotifier<int> failed = ValueNotifier<int>(0);

  Future<void> refreshCounts() async {
    pending.value = (await queue.load()).length;
    failed.value = (await queue.deadLetters()).length;
  }

  /// Run a mutating request. If the network is down (ApiError.status == 0) the op is
  /// captured in the offline queue and we return a marker instead of throwing, so the
  /// cashier can keep working. A real server rejection (4xx/5xx) still throws so the UI
  /// can show it. On any success we mark ourselves online.
  Future<dynamic> mutate(
    ShopApi api,
    String path, {
    Map<String, dynamic>? body,
    String? method,
    String? label,
    bool queueWhenOffline = true,
  }) async {
    final verb = method ?? (body == null ? 'GET' : 'POST');
    final requestId = queueWhenOffline ? queue.newRequestId() : null;
    final payload = requestId == null ? body : <String, dynamic>{...?body, 'requestId': requestId};
    try {
      final result = await api.request(path, body: payload, method: verb, timeout: const Duration(seconds: 30));
      online.value = true;
      return result;
    } on ApiError catch (e) {
      if (e.status == 0) online.value = false;
      if (e.status == 0 && queueWhenOffline) {
        final op = await queue.enqueue(path, body: body, method: verb, label: label, requestId: requestId);
        await refreshCounts();
        return {'queued': true, 'requestId': op.requestId};
      }
      rethrow;
    }
  }

  /// Replay everything the queue holds. Call when connectivity returns (e.g. after a
  /// successful read, or on a timer). Updates the counts and the online flag.
  Future<int> sync(ShopApi api) async {
    final sent = await queue.flush(api, allowReplay: allowReplay);
    await refreshCounts();
    if (pending.value == 0) online.value = true;
    return sent;
  }

  /// A request that succeeded elsewhere (e.g. the periodic refresh) proves we're online:
  /// let the controller know so it can flip the banner and drain the queue.
  Future<void> markOnline(ShopApi api) async {
    online.value = true;
    if ((await queue.load()).isNotEmpty) await sync(api);
  }

  void markOffline() => online.value = false;

  void dispose() {
    online.dispose();
    pending.dispose();
    failed.dispose();
  }
}
