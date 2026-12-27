import 'dart:convert';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'api.dart';

/// v2 offline mirror: keeps a local copy of the shop's syncable data (devices, café menu, settings,
/// customers) fed by the server's /api/sync/pull. Incremental via a cursor, persisted to disk, so the
/// app has real data to read when the internet drops. The offline action queue (stage 3) builds on this.
class SyncCache {
  SyncCache(this.storage);
  final FlutterSecureStorage storage;
  static const _key = 'cybertime-sync-v1';

  int cursor = 0;
  final Map<String, Map<String, dynamic>> devices = {};
  final Map<String, Map<String, dynamic>> menu = {};
  final Map<String, Map<String, dynamic>> settings = {};
  final Map<String, Map<String, dynamic>> customers = {};
  DateTime? syncedAt;
  bool _pulling = false;

  List<Map<String, dynamic>> get deviceList => devices.values.toList();
  List<Map<String, dynamic>> get menuList => menu.values.toList();
  List<Map<String, dynamic>> get customerList => customers.values.toList();
  String? setting(String key) => settings[key]?['value']?.toString();

  Future<void> load() async {
    try {
      final raw = await storage.read(key: _key);
      if (raw == null) return;
      final j = jsonDecode(raw) as Map<String, dynamic>;
      cursor = (j['cursor'] as num?)?.toInt() ?? 0;
      _fill(devices, j['devices'], 'id');
      _fill(menu, j['menu'], 'id');
      _fill(settings, j['settings'], 'key');
      _fill(customers, j['customers'], 'id');
    } catch (_) {
      /* A missing or unreadable cache just means we start empty and pull fresh. */
    }
  }

  static void _fill(Map<String, Map<String, dynamic>> into, dynamic list, String keyField) {
    if (list is! List) return;
    for (final e in list) {
      if (e is Map) {
        final m = Map<String, dynamic>.from(e);
        into['${m[keyField]}'] = m;
      }
    }
  }

  /// Pull everything changed since the last cursor and merge it in. Returns true on success.
  Future<bool> pull(ShopApi client) async {
    if (_pulling) return false;
    _pulling = true;
    try {
      final res = await client.request('/api/sync/pull?since=$cursor');
      if (res is! Map) return false;
      if (res['devices'] is List) { devices.clear(); _merge(devices, res['devices'], 'id'); }
      _merge(menu, res['menu'], 'id');
      _merge(settings, res['settings'], 'key');
      _merge(customers, res['customers'], 'id');
      cursor = (res['cursor'] as num?)?.toInt() ?? cursor;
      syncedAt = DateTime.now();
      await _save();
      return true;
    } catch (_) {
      return false; // offline or server down — the existing cache stays valid
    } finally { _pulling = false; }
  }

  static void _merge(Map<String, Map<String, dynamic>> into, dynamic list, String keyField) {
    if (list is! List) return;
    for (final e in list) {
      if (e is Map) {
        final m = Map<String, dynamic>.from(e);
        into['${m[keyField]}'] = m;
      }
    }
  }

  Future<void> _save() async {
    try {
      await storage.write(
        key: _key,
        value: jsonEncode({
          'cursor': cursor,
          'devices': devices.values.toList(),
          'menu': menu.values.toList(),
          'settings': settings.values.toList(),
          'customers': customers.values.toList(),
        }),
      );
    } catch (_) {
      /* Best-effort cache; losing it only means a fuller pull next time. */
    }
  }

  Future<void> clear() async {
    cursor = 0;
    devices.clear();
    menu.clear();
    settings.clear();
    customers.clear();
    try {
      await storage.delete(key: _key);
    } catch (_) {}
  }
}
