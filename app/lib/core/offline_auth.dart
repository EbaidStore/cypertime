import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Remembers the last successful owner/cashier sign-in so the cashier can still open the
/// app when the cloud server is unreachable (cold-started, down, or no internet).
///
/// We never store the password itself — only a random-salted SHA-256 of it — alongside the
/// issued token and a snapshot of the login profile, all kept in the OS secure store.
/// Offline sign-in only unlocks the cached session for the SAME server origin and username;
/// the app then runs in its normal offline mode (reads from cache, queues mutations) until
/// the server is reachable again.
class OfflineAuth {
  OfflineAuth([FlutterSecureStorage? storage])
    : _s = storage ?? const FlutterSecureStorage();
  final FlutterSecureStorage _s;
  static const _key = 'ct-offline-login-v1';

  static String _hash(String password, String salt) =>
      sha256.convert(utf8.encode('$salt:$password')).toString();

  /// Call after a successful online login to enable offline sign-in next time.
  Future<void> remember({
    required String origin,
    required String username,
    required String password,
    required String token,
    required Map<String, dynamic> profile,
  }) async {
    try {
      final salt = base64Url.encode(
        List<int>.generate(16, (_) => Random.secure().nextInt(256)),
      );
      await _s.write(
        key: _key,
        value: jsonEncode({
          'origin': origin,
          'username': username,
          'salt': salt,
          'hash': _hash(password, salt),
          'token': token,
          'profile': profile,
        }),
      );
    } catch (_) {
      // Offline login is a convenience; never block a successful online login over it.
    }
  }

  /// Refresh the cached token and the device board on every successful online sync, so an
  /// offline sign-in restores the latest devices (not an empty list). Kept separate from
  /// the main board cache, which is wiped on logout — this one survives so the shop can
  /// still work offline after a logout. No-op if there is no remembered login yet.
  Future<void> saveBoard({
    required String origin,
    String? token,
    required List<Map<String, dynamic>> devices,
  }) async {
    try {
      final raw = await _s.read(key: _key);
      if (raw == null || raw.isEmpty) return;
      final d = jsonDecode(raw) as Map<String, dynamic>;
      if (d['origin'] != origin) return;
      if (token != null) d['token'] = token;
      d['devices'] = devices;
      d['boardAt'] = DateTime.now().toIso8601String();
      await _s.write(key: _key, value: jsonEncode(d));
    } catch (_) {}
  }

  /// Returns the cached {token, profile, devices} when the offline credentials match the
  /// stored record for this exact server + username, otherwise null.
  Future<Map<String, dynamic>?> verify({
    required String origin,
    required String username,
    required String password,
  }) async {
    try {
      final raw = await _s.read(key: _key);
      if (raw == null || raw.isEmpty) return null;
      final d = jsonDecode(raw) as Map<String, dynamic>;
      if (d['origin'] != origin || d['username'] != username) return null;
      if (d['hash'] != _hash(password, d['salt'] as String)) return null;
      return {
        'token': d['token'] as String,
        'profile': (d['profile'] as Map).cast<String, dynamic>(),
        'devices': (d['devices'] as List? ?? const [])
            .map((e) => (e as Map).cast<String, dynamic>())
            .toList(),
      };
    } catch (_) {
      return null;
    }
  }

  Future<void> clear() async {
    try {
      await _s.delete(key: _key);
    } catch (_) {}
  }
}
