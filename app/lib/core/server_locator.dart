// Finds the shop server without asking the user for an address.
part of '../main.dart';

const serverStorageKey = 'cybertime-server';
const serverBeaconPort = 34291;

class ServerLocator {
  ServerLocator(this.storage);
  final FlutterSecureStorage storage;

  /// Order: build-time override (tests/kiosk) -> the page origin on the web (the server serves the app)
  /// -> the last server that worked on this device -> a LAN broadcast from the shop server.
  Future<String?> find({Duration listen = const Duration(seconds: 6)}) async {
    if (kIsWeb) {
      // On the web the app is served BY the server, so the page origin is the server.
      final base = Uri.base;
      if (base.scheme.startsWith('http') && base.host.isNotEmpty) {
        return '${base.scheme}://${base.host}${base.hasPort ? ':${base.port}' : ''}';
      }
      return defaultServer.isNotEmpty ? defaultServer : null;
    }
    // Prefer the shop's OWN server on the same Wi-Fi: it does the full job locally — device control,
    // the bill on the console screen, invoices, revenue and shifts — with no internet needed. Only if
    // no local server is found do we fall back to the built-in cloud server, then the last one used.
    final lan = await listenForBeacon(
        listen > const Duration(seconds: 3) ? const Duration(seconds: 3) : listen);
    if (lan != null) return lan;
    if (defaultServer.isNotEmpty) return defaultServer;
    try {
      final saved = await storage.read(key: serverStorageKey);
      if (saved != null && saved.isNotEmpty) return saved;
    } catch (_) {}
    return null;
  }

  Future<void> remember(String origin) async {
    try {
      await storage.write(key: serverStorageKey, value: origin);
    } catch (_) {}
  }

  Future<void> forget() async {
    try {
      await storage.delete(key: serverStorageKey);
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
