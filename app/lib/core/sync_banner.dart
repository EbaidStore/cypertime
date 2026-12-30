import 'package:flutter/material.dart';

import 'sync_controller.dart';

/// A thin banner that appears only when there is something to tell the cashier:
/// working offline, operations waiting to sync, or operations that failed to sync.
class SyncStatusBanner extends StatelessWidget {
  const SyncStatusBanner({super.key, required this.controller, this.onRetry});

  final SyncController controller;
  final Future<void> Function()? onRetry;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: Listenable.merge([controller.online, controller.pending, controller.failed, controller.storageError]),
      builder: (context, _) {
        final online = controller.online.value;
        final pending = controller.pending.value;
        final failed = controller.failed.value;
        final storageError = controller.storageError.value;
        if (online && pending == 0 && failed == 0 && !storageError) return const SizedBox.shrink();

        final cs = Theme.of(context).colorScheme;
        final bool bad = failed > 0 || storageError;
        final Color bg = bad
            ? cs.errorContainer
            : (!online ? cs.tertiaryContainer : cs.secondaryContainer);
        final parts = <String>[
          if (!online) 'الاتصال بالسيرفر متعطل',
          if (storageError) 'تعذرت مراجعة الطلبات المحفوظة',
          if (pending > 0) '$pending عملية في انتظار المزامنة',
          if (failed > 0) '$failed عملية فشلت',
        ];
        return Material(
          color: bg,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            child: Row(
              children: [
                Icon(bad ? Icons.sync_problem : (online ? Icons.sync : Icons.cloud_off), size: 18),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(parts.join(' · '),
                      style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
                ),
                if (onRetry != null && (!online || pending > 0 || storageError))
                  TextButton(onPressed: () => onRetry!(), child: const Text('مزامنة الآن')),
              ],
            ),
          ),
        );
      },
    );
  }
}
