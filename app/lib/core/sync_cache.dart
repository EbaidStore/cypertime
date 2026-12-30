import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'api.dart';

/// Read-only mirror. Never creates sessions or invoices when offline.
/// Each account+shop+origin gets its own storage, and pages commit together.
class SyncCache {
  SyncCache(this.storage, {String scope = 'unbound'})
    : _key = 'cybertime-sync-v2:$scope';
  final FlutterSecureStorage storage;
  final String _key;
  int cursor = 0;
  final Map<String, Map<String, dynamic>> devices = {};
  final Map<String, Map<String, dynamic>> menu = {};
  final Map<String, Map<String, dynamic>> settings = {};
  final Map<String, Map<String, dynamic>> customers = {};
  DateTime? syncedAt;
  Future<bool>? _active;
  Future<bool> pull(ShopApi client) =>
      _active ??= _pull(client).whenComplete(() => _active = null);

  Future<bool> freshPull(ShopApi client) async {
    final previous = _active;
    final generation = _generation;
    if (previous != null) await previous;
    if (generation != _generation) return false;
    return pull(client);
  }

  int _generation = 0;

  List<Map<String, dynamic>> get deviceList => devices.values.toList();
  List<Map<String, dynamic>> get menuList => menu.values.toList();
  List<Map<String, dynamic>> get customerList => customers.values.toList();
  String? setting(String key) => settings[key]?['value']?.toString();

  Future<void> load() async {
    final g = _generation;
    try {
      final raw = await storage.read(key: _key);
      if (raw == null || g != _generation) return;
      final j = jsonDecode(raw) as Map<String, dynamic>;
      cursor = (j['cursor'] as num?)?.toInt() ?? 0;
      _merge(devices, j['devices'], 'id');
      _merge(menu, j['menu'], 'id');
      _merge(settings, j['settings'], 'key');
      _merge(customers, j['customers'], 'id');
    } catch (_) {}
  }

  static void _merge(
    Map<String, Map<String, dynamic>> into,
    dynamic list,
    String field,
  ) {
    if (list is! List) return;
    for (final e in list) {
      if (e is Map && e[field] != null) {
        into['${e[field]}'] = Map<String, dynamic>.from(e);
      }
    }
  }

  Future<bool> _pull(ShopApi client) async {
    final generation = _generation;
    final baseline = cursor;
    // Repeat a short window to accommodate transactions committed after the previous pull.
    final since = baseline > 120 ? baseline - 120 : 0;
    final nextDevices = <String, Map<String, dynamic>>{};
    final nextMenu = Map<String, Map<String, dynamic>>.of(menu);
    final nextSettings = Map<String, Map<String, dynamic>>.of(settings);
    final nextCustomers = Map<String, Map<String, dynamic>>.of(customers);
    var pointer = 0;
    int? until;
    try {
      for (var page = 0; page < 500; page++) {
        final res = await client.request(
          '/api/sync/pull?since=$since&afterId=$pointer${until == null ? "" : "&until=$until"}',
        );
        if (res is! Map ||
            res['ok'] != true ||
            generation != _generation ||
            !res.containsKey('nextAfterId') ||
            res['devices'] is! List ||
            res['menu'] is! List ||
            res['settings'] is! List ||
            res['customers'] is! List)
          return false;
        until ??= (res['until'] as num?)?.toInt();
        nextDevices.clear();
        _merge(nextDevices, res['devices'], 'id');
        _merge(nextMenu, res['menu'], 'id');
        _merge(nextSettings, res['settings'], 'key');
        _merge(nextCustomers, res['customers'], 'id');
        final after = (res['nextAfterId'] as num?)?.toInt();
        if (after != null) {
          if (after <= pointer || until == null) return false;
          pointer = after;
          continue;
        }
        final complete = (res['cursor'] as num?)?.toInt();
        if (complete == null ||
            complete < baseline ||
            generation != _generation)
          return false;
        if (nextDevices.length != (res['devices'] as List).length) return false;
        await storage.write(
          key: _key,
          value: jsonEncode({
            'cursor': complete,
            'devices': nextDevices.values.toList(),
            'menu': nextMenu.values.toList(),
            'settings': nextSettings.values.toList(),
            'customers': nextCustomers.values.toList(),
          }),
        );
        if (generation != _generation) {
          await storage.delete(key: _key);
          return false;
        }
        devices
          ..clear()
          ..addAll(nextDevices);
        menu
          ..clear()
          ..addAll(nextMenu);
        settings
          ..clear()
          ..addAll(nextSettings);
        customers
          ..clear()
          ..addAll(nextCustomers);
        cursor = complete;
        syncedAt = DateTime.now();
        return generation == _generation;
      }
      return false;
    } catch (_) {
      return false;
    }
  }

  Future<void> clear() async {
    _generation++;
    cursor = 0;
    syncedAt = null;
    devices.clear();
    menu.clear();
    settings.clear();
    customers.clear();
    try {
      await storage.delete(key: _key);
    } catch (_) {}
  }
}
