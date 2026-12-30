// Finds the shop server without asking the user for an address.
part of '../main.dart';

const serverStorageKey = 'cybertime-server';
const serverBeaconPort = 34291;

class ServerLocator {
  ServerLocator(this.storage);
  final FlutterSecureStorage storage;

  /// Page origin on the web; last authenticated origin, then configured default, on native.
  Future<String?> find({Duration listen = const Duration(seconds: 6)}) async {
    if (kIsWeb) {
      // On the web the app is served BY the server, so the page origin is the server.
      final base = Uri.base;
      if (base.scheme.startsWith('http') && base.host.isNotEmpty) {
        return '${base.scheme}://${base.host}${base.hasPort ? ':${base.port}' : ''}';
      }
      return defaultServer.isNotEmpty ? defaultServer : null;
    }
    // Reuse the last authenticated server, never an untrusted discovery announcement.
    try {
      final saved = await storage.read(key: serverStorageKey);
      if (saved != null && saved.isNotEmpty) return saved;
    } catch (_) {}
    // Use the configured shared origin on new installations, equally on phones and desktops.
    if (defaultServer.isNotEmpty) return defaultServer;
    // UDP beacons are not authenticated. Never silently send login credentials to one.
    return null;
  }

  Future<String?> previous(bool local) async {
    try {
      final value = await storage.read(key: local ? 'ct-lan-origin' : 'ct-remote-origin');
      if (value == null) return null;
      final saved = ShopApi.parseOrigin(value, allowLocalHttp: allowLocalHttp);
      if (ShopApi.localAddress(saved) == local) return saved.origin;
    } catch (_) {}
    return null;
  }

  Future<void> remember(String origin) async {
    try {
      await storage.write(key: serverStorageKey, value: origin);
      final local = ShopApi.localAddress(Uri.parse(origin));
      await storage.write(key: local ? 'ct-lan-origin' : 'ct-remote-origin', value: origin);
    } catch (_) {}
  }

  Future<void> forget() async {
    try {
      await storage.delete(key: serverStorageKey);
      await storage.delete(key: 'ct-lan-origin');
      await storage.delete(key: 'ct-remote-origin');
    } catch (_) {}
  }

  /// The shop server broadcasts {"service":"cybertime-server","port":5080} on UDP 34291 every 2 seconds.
  static Future<String?> listenForBeacon(Duration wait) async {
    if (kIsWeb) return null;
    RawDatagramSocket? socket;
    try {
      socket = await RawDatagramSocket.bind(
        InternetAddress.anyIPv4,
        serverBeaconPort,
        reuseAddress: true,
      );
      final found = Completer<String?>();
      final sub = socket.listen((event) {
        if (event != RawSocketEvent.read || found.isCompleted) return;
        final packet = socket?.receive();
        if (packet == null || packet.data.length > 512) return;
        try {
          final json = jsonDecode(utf8.decode(packet.data));
          if (json is! Map || json['service'] != 'cybertime-server') return;
          final port = json['port'];
          if (port is! int || port < 1 || port > 65535) return;
          final ip = packet.address.address;
          final origin = ShopApi.parseOrigin(
            'http://$ip:$port',
            allowLocalHttp: true,
          );
          found.complete('${origin.scheme}://${origin.host}:${origin.port}');
        } catch (_) {}
      });
      final result = await found.future.timeout(wait, onTimeout: () => null);
      await sub.cancel();
      return result;
    } catch (_) {
      return null;
    } finally {
      socket?.close();
    }
  }
}
