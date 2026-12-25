import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/services.dart' show rootBundle;

/// Links a modded PS4/PS5 over the LOCAL network, exactly the way the PC server does:
/// uploads the plugin + payload over the console's GoldHEN/etaHEN FTP, fixes plugins.ini /
/// config.ini so the lock plugin loads, then launches the payload ELF through the on-console
/// loader port. No PC and no internet needed — only that the phone and the console are on the
/// same Wi-Fi. This is the "phone uploads the payload itself" piece.
class LanLink {
  // Bundled payload binaries (shipped inside the app).
  static const _elfPs4 = 'assets/payload/playtime_guard.elf';
  static const _elfPs5 = 'assets/payload/playtime_guard_ps5.elf';
  static const _prx = 'assets/payload/cybertime_input.prx';

  // Fixed remote paths on the console (same as the server uses).
  static const pluginRemote = '/data/GoldHEN/plugins/cybertime_input.prx';
  static const pluginsIni = '/data/GoldHEN/plugins.ini';
  static const configIni = '/data/GoldHEN/config.ini';
  static const elfRemote = '/data/playtime-guard/playtime_guard.elf';

  static int ftpPort(String type) => type == 'ps5' ? 1337 : 2121;
  static List<int> loaderPorts(String type) =>
      type == 'ps5' ? const [9021] : const [9090, 9021];

  final void Function(String step)? onStep;
  LanLink({this.onStep});
  void _say(String s) => onStep?.call(s);

  /// Full link: upload plugin + payload, fix the GoldHEN config, and launch the payload.
  Future<LinkResult> linkDevice({
    required String ip,
    String type = 'ps4',
    Duration timeout = const Duration(seconds: 25),
  }) async {
    try {
      final prx = (await rootBundle.load(_prx)).buffer.asUint8List();
      final elf = (await rootBundle.load(type == 'ps5' ? _elfPs5 : _elfPs4))
          .buffer
          .asUint8List();
      if (!_validElf(elf)) {
        return LinkResult(false, 'ملف البايلود غير صالح');
      }

      final ch = _Ftp(ip, ftpPort(type));
      _say('بتصل بالجهاز على الشبكة…');
      await ch.connect(timeout);
      try {
        _say('برفع البلجن…');
        await ch.mkd('/data/GoldHEN/plugins');
        await ch.store(pluginRemote, prx);

        _say('بظبط إعدادات GoldHEN…');
        final iniNow = await _tryRead(ch, pluginsIni);
        await ch.store(pluginsIni, utf8.encode(mergePluginsIni(iniNow)));
        final cfgNow = await _tryRead(ch, configIni);
        if (cfgNow != null) {
          await ch.store(configIni, utf8.encode(enablePluginLoader(cfgNow)));
        }

        _say('برفع البايلود…');
        await ch.mkd('/data/playtime-guard');
        await ch.store(elfRemote, elf);
      } finally {
        ch.close();
      }

      _say('بشغّل البايلود…');
      final launched = await _launch(ip, elf, type, timeout);
      if (!launched.ok) return LinkResult(false, launched.error);

      _say('تم الربط ✅');
      return LinkResult(true, null, loaderPort: launched.port);
    } on SocketException catch (e) {
      return LinkResult(false, 'مش قادر أوصل للجهاز: ${e.message}');
    } on TimeoutException {
      return LinkResult(false, 'الجهاز مش بيرد — اتأكد إنه شغّال و FTP مفعّل');
    } catch (e) {
      return LinkResult(false, 'خطأ في الربط: $e');
    }
  }

  Future<String?> _tryRead(_Ftp ch, String path) async {
    try {
      final b = await ch.read(path, 1 << 20);
      return utf8.decode(b, allowMalformed: true);
    } catch (_) {
      return null;
    }
  }

  // Send the raw ELF to the console's loader port (GoldHEN BinLoader 9090 / elfldr 9021).
  Future<_Launch> _launch(
      String ip, Uint8List elf, String type, Duration timeout) async {
    String? last;
    for (final port in loaderPorts(type)) {
      Socket? s;
      try {
        s = await Socket.connect(ip, port, timeout: timeout);
        s.setOption(SocketOption.tcpNoDelay, true);
        s.add(elf);
        await s.flush();
        await s.close();
        return _Launch(true, port, null);
      } catch (_) {
        last = type == 'ps5'
            ? 'شغّل etaHEN/elfldr على الـ PS5'
            : 'فعّل BinLoader Server في إعدادات GoldHEN';
      } finally {
        try {
          s?.destroy();
        } catch (_) {}
      }
    }
    return _Launch(false, null, 'لودر البايلود مش فاتح. $last');
  }

  static bool _validElf(Uint8List b) =>
      b.length > 4 && b[0] == 0x7f && b[1] == 0x45 && b[2] == 0x4c && b[3] == 0x46;

  // ---- GoldHEN config helpers (ported from the server) ----

  /// Force PluginLoader_Enabled = 1 so GoldHEN actually reads plugins.ini.
  static String enablePluginLoader(String existing) {
    var cfg = existing.replaceAll('\r\n', '\n');
    final enabled = RegExp(r'^PluginLoader_Enabled\s*=\s*\d+', multiLine: true);
    if (enabled.hasMatch(cfg)) {
      return cfg.replaceAll(enabled, 'PluginLoader_Enabled = 1');
    }
    final header = RegExp(r'^\[PluginLoader\]', multiLine: true);
    if (header.hasMatch(cfg)) {
      return cfg.replaceFirst(
          RegExp(r'^\[PluginLoader\]\n', multiLine: true),
          '[PluginLoader]\nPluginLoader_Enabled = 1\n');
    }
    return '${cfg.trimRight()}\n\n[PluginLoader]\nPluginLoader_Enabled = 1\n';
  }

  static String _normPrx(String t) {
    t = t.trim();
    while (t.contains('//')) {
      t = t.replaceAll('//', '/');
    }
    return t;
  }

  /// Rebuild plugins.ini: [default] first with our plugin, keeping the owner's own
  /// plugins, dropping the junk ([settings], test/competing locks, broken paths).
  static String mergePluginsIni(String? existing) {
    final def = <String>[];
    final sections = <MapEntry<String, List<String>>>[];
    var cur = def;
    var skip = false;
    for (final raw
        in (existing ?? '').replaceAll('\r\n', '\n').replaceAll('\r', '\n').split('\n')) {
      final t = raw.trim();
      if (t.isEmpty) continue;
      if (t.startsWith('[') && t.endsWith(']')) {
        if (t.toLowerCase() == '[settings]') {
          skip = true;
          continue;
        }
        skip = false;
        if (t.toLowerCase() == '[default]') {
          cur = def;
        } else {
          final l = <String>[];
          sections.add(MapEntry(t, l));
          cur = l;
        }
        continue;
      }
      if (skip) continue;
      final path = _normPrx(t);
      if (!path.startsWith('/') || !path.toLowerCase().endsWith('.prx')) continue;
      if (path.toLowerCase().endsWith('cybertime_test.prx')) continue;
      if (path.toLowerCase().endsWith('waqtak_lock.prx')) continue;
      if (path.toLowerCase() == pluginRemote.toLowerCase()) continue;
      if (!cur.any((x) => x.toLowerCase() == path.toLowerCase())) cur.add(path);
    }
    final out = StringBuffer();
    out.writeln('[default]');
    out.writeln(pluginRemote); // ours first
    for (final p in def) {
      out.writeln(p);
    }
    for (final s in sections) {
      out.writeln(s.key);
      for (final p in s.value) {
        out.writeln(p);
      }
    }
    return out.toString();
  }
}

class LinkResult {
  final bool ok;
  final String? error;
  final int? loaderPort;
  LinkResult(this.ok, this.error, {this.loaderPort});
}

class _Launch {
  final bool ok;
  final int? port;
  final String? error;
  _Launch(this.ok, this.port, this.error);
}

/// Minimal FTP client (control + passive data), enough for STOR / RETR / MKD against
/// GoldHEN's and etaHEN's FTP servers.
class _Ftp {
  final String host;
  final int port;
  late Socket _ctrl;
  final List<int> _buf = [];
  StreamSubscription<Uint8List>? _sub;
  final List<String> _pending = [];
  Completer<void>? _wake;

  _Ftp(this.host, this.port);

  Future<void> connect(Duration timeout) async {
    _ctrl = await Socket.connect(host, port, timeout: timeout);
    _sub = _ctrl.listen(_onData, onError: (_) {}, onDone: () {});
    await _reply(timeout); // 220 banner
    final u = await _cmd('USER anonymous', timeout);
    if (u.startsWith('331')) {
      await _expect('PASS cybercafe@', '230', timeout);
    } else if (!u.startsWith('230')) {
      throw const SocketException('FTP رفض الدخول');
    }
    await _cmd('TYPE I', timeout);
  }

  void _onData(Uint8List data) {
    _buf.addAll(data);
    while (true) {
      final nl = _buf.indexOf(0x0a);
      if (nl < 0) break;
      final line = utf8.decode(_buf.sublist(0, nl), allowMalformed: true).trimRight();
      _buf.removeRange(0, nl + 1);
      _pending.add(line);
    }
    final w = _wake;
    _wake = null;
    w?.complete();
  }

  Future<String> _nextLine(Duration timeout) async {
    final deadline = DateTime.now().add(timeout);
    while (_pending.isEmpty) {
      final rem = deadline.difference(DateTime.now());
      if (rem <= Duration.zero) throw TimeoutException('FTP');
      final w = Completer<void>();
      _wake = w;
      await w.future.timeout(rem, onTimeout: () {
        _wake = null;
      });
    }
    return _pending.removeAt(0);
  }

  // Read one FTP reply (handles multi-line "code-...\ncode final").
  Future<String> _reply(Duration timeout) async {
    String? code;
    while (true) {
      final line = await _nextLine(timeout);
      if (line.length >= 4 && RegExp(r'^\d\d\d[ -]').hasMatch(line)) {
        final c = line.substring(0, 3);
        final sep = line[3];
        if (sep == ' ' && (code == null || code == c)) return line;
        if (sep == '-') code = c;
      }
    }
  }

  Future<String> _cmd(String c, Duration timeout) async {
    _ctrl.write('$c\r\n');
    await _ctrl.flush();
    return _reply(timeout);
  }

  Future<void> _expect(String c, String code, Duration timeout) async {
    final r = await _cmd(c, timeout);
    if (!r.startsWith(code)) throw SocketException('FTP: $c -> $r');
  }

  Future<Socket> _data(Duration timeout) async {
    final r = await _cmd('PASV', timeout);
    final m = RegExp(r'\((\d+),(\d+),(\d+),(\d+),(\d+),(\d+)\)').firstMatch(r);
    if (m == null) throw const SocketException('PASV غير متوقع');
    final p = int.parse(m.group(5)!) * 256 + int.parse(m.group(6)!);
    return Socket.connect(host, p, timeout: timeout);
  }

  Future<void> mkd(String dir) async {
    try {
      await _cmd('MKD $dir', const Duration(seconds: 8));
    } catch (_) {/* exists is fine */}
  }

  Future<void> store(String remote, List<int> bytes,
      {Duration timeout = const Duration(seconds: 30)}) async {
    final d = await _data(timeout);
    final reply = await _cmd('STOR $remote', timeout);
    if (!reply.startsWith('150') && !reply.startsWith('125')) {
      d.destroy();
      throw SocketException('FTP رفض الرفع: $reply');
    }
    d.add(bytes);
    await d.flush();
    await d.close();
    await _finish(timeout);
  }

  Future<Uint8List> read(String remote, int limit,
      {Duration timeout = const Duration(seconds: 20)}) async {
    final d = await _data(timeout);
    final reply = await _cmd('RETR $remote', timeout);
    if (!reply.startsWith('150') && !reply.startsWith('125')) {
      d.destroy();
      throw SocketException('FTP رفض القراءة: $reply');
    }
    final out = <int>[];
    await for (final chunk in d) {
      out.addAll(chunk);
      if (out.length > limit) break;
    }
    await _finish(timeout);
    return Uint8List.fromList(out);
  }

  Future<void> _finish(Duration timeout) async {
    final r = await _reply(timeout);
    if (!r.startsWith('226') && !r.startsWith('250')) {
      throw SocketException('FTP لم يؤكد النقل: $r');
    }
  }

  void close() {
    try {
      _ctrl.write('QUIT\r\n');
    } catch (_) {}
    _sub?.cancel();
    try {
      _ctrl.destroy();
    } catch (_) {}
  }
}

/// Info about a payload the phone discovered on the LAN (UDP announce on 34290).
class PayloadInfo {
  final String ip;
  final int port;
  final String name;
  final String platform;
  PayloadInfo(this.ip, this.port, this.name, this.platform);
}

/// Direct, server-less control of a linked console. The payload on the PS4/PS5 runs its own
/// HTTP server (port 34288) and takes the same session commands the PC server sends. The phone
/// reads the console's token over FTP, tells the payload to heartbeat to THIS phone (so the
/// anti-theft lease stays alive), then drives sessions directly. No PC, no internet.
class LocalConsole {
  final String ip;
  final int port;
  final String token;
  final HttpClient _http = HttpClient()..connectionTimeout = const Duration(seconds: 8);
  HttpServer? _agent;

  LocalConsole({required this.ip, required this.token, this.port = 34288});

  static const _tokenFile = '/data/playtime-guard/lan.json';

  /// Read the console's auth token over FTP (the payload wrote it on first boot).
  static Future<String?> readToken(String ip, {String type = 'ps4'}) async {
    final ch = _Ftp(ip, LanLink.ftpPort(type));
    try {
      await ch.connect(const Duration(seconds: 8));
      final bytes = await ch.read(_tokenFile, 1 << 16);
      final j = jsonDecode(utf8.decode(bytes, allowMalformed: true));
      final t = (j is Map) ? j['token'] : null;
      return (t is String && t.length == 64) ? t : null;
    } catch (_) {
      return null;
    } finally {
      ch.close();
    }
  }

  /// Listen for payloads announcing themselves on the LAN (UDP broadcast 34290).
  static Stream<PayloadInfo> discover(
      {Duration window = const Duration(seconds: 6)}) async* {
    RawDatagramSocket? sock;
    try {
      sock = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 34290,
          reuseAddress: true);
      final deadline = DateTime.now().add(window);
      final seen = <String>{};
      await for (final _ in sock.timeout(window, onTimeout: (s) => s.close())) {
        final dg = sock.receive();
        if (dg == null) continue;
        try {
          final j = jsonDecode(utf8.decode(dg.data, allowMalformed: true));
          if (j is Map && j['service'] == 'playtime-guard') {
            final ip = dg.address.address;
            if (seen.add(ip)) {
              yield PayloadInfo(ip, (j['port'] as num?)?.toInt() ?? 34288,
                  '${j['name'] ?? ''}', '${j['platform'] ?? 'ps4'}');
            }
          }
        } catch (_) {}
        if (DateTime.now().isAfter(deadline)) break;
      }
    } finally {
      sock?.close();
    }
  }

  /// Actively scan the local /24 subnet for a modded console WITHOUT needing the payload first:
  /// a GoldHEN PS4 answers FTP on 2121, an etaHEN PS5 on 1337. This mirrors the PC server's
  /// first-link scan but runs on THIS device, so first-time linking works with a cloud server too.
  static Future<List<PayloadInfo>> scanSubnet(
      {Duration perHost = const Duration(milliseconds: 700),
      void Function(int done, int total)? onProgress}) async {
    final myIp = await _localIp();
    if (myIp == null) return [];
    final dot = myIp.lastIndexOf('.');
    final base = myIp.substring(0, dot + 1); // e.g. "192.168.1."
    final mine = myIp.substring(dot + 1);
    final found = <String, PayloadInfo>{};

    // Does a TCP port answer with an FTP banner ("220 ...")? GoldHEN/etaHEN FTP servers do.
    Future<bool> ftp(String ip, int port) async {
      Socket? s;
      try {
        s = await Socket.connect(ip, port, timeout: perHost);
        final data = await s.timeout(perHost).first;
        return utf8.decode(data, allowMalformed: true).startsWith('220');
      } catch (_) {
        return false;
      } finally {
        try {
          s?.destroy();
        } catch (_) {}
      }
    }

    final hosts = <int>[];
    for (var n = 1; n <= 254; n++) {
      if (n.toString() != mine) hosts.add(n);
    }
    var done = 0;
    const batch = 32;
    for (var i = 0; i < hosts.length; i += batch) {
      await Future.wait(hosts.skip(i).take(batch).map((n) async {
        final ip = '$base$n';
        final r = await Future.wait([ftp(ip, 1337), ftp(ip, 2121)]);
        if (r[0]) {
          found[ip] = PayloadInfo(ip, 34288, '', 'ps5');
        } else if (r[1]) {
          found[ip] = PayloadInfo(ip, 34288, '', 'ps4');
        }
        done++;
        onProgress?.call(done, hosts.length);
      }));
    }
    return found.values.toList();
  }

  Map<String, String> get _headers =>
      {'Authorization': 'Bearer $token', 'Content-Type': 'application/json'};

  Future<Map<String, dynamic>> _send(String method, String path,
      [Map<String, dynamic>? body]) async {
    final req = await _http.openUrl(method, Uri.parse('http://$ip:$port$path'));
    _headers.forEach(req.headers.set);
    if (body != null) req.add(utf8.encode(jsonEncode(body)));
    final res = await req.close().timeout(const Duration(seconds: 10));
    final text = await utf8.decoder.bind(res).join();
    final j = text.isEmpty ? <String, dynamic>{} : jsonDecode(text);
    if (res.statusCode >= 400) {
      throw Exception((j is Map && j['error'] != null)
          ? '${j['error']}'
          : 'HTTP ${res.statusCode}');
    }
    return (j is Map) ? j.cast<String, dynamic>() : <String, dynamic>{};
  }

  Future<Map<String, dynamic>> status() => _send('GET', '/api/status');
  Future<void> setName(String name) => _send('POST', '/api/device', {'name': name});

  /// Tell the payload to heartbeat to [agentUrl] (this phone) so the lease stays alive.
  Future<void> pairAgent(String agentUrl, {int intervalMs = 2000}) =>
      _send('POST', '/api/agent',
          {'enabled': true, 'url': agentUrl, 'intervalMs': intervalMs});

  Future<void> startSession(int minutes) => _send('POST', '/api/session/start',
      {'mode': 'session', 'scope': 'session', 'minutes': minutes, 'leaseSeconds': 300});
  Future<void> extend(int minutes) =>
      _send('POST', '/api/session/extend', {'minutes': minutes});
  Future<void> pause() => _send('POST', '/api/session/pause', {});
  Future<void> resume() => _send('POST', '/api/session/resume', {});
  Future<void> stop() =>
      _send('POST', '/api/session/stop', {'powerAction': 'none'});
  Future<void> notify(String text) =>
      _send('POST', '/api/notify', {'text': text});

  /// Run a tiny HTTP endpoint the payload heartbeats to, renewing the lease (dead-man switch).
  /// Returns the agent URL to hand to [pairAgent]. Keeps the console locked-safe if the phone leaves.
  Future<String?> startAgentServer({int leaseSeconds = 300}) async {
    _agent = await HttpServer.bind(InternetAddress.anyIPv4, 0, shared: true);
    _agent!.listen((req) async {
      try {
        req.response.headers.contentType = ContentType.json;
        req.response.write(jsonEncode(
            {'ok': true, 'leaseSeconds': leaseSeconds, 'intervalMs': 2000}));
      } catch (_) {}
      await req.response.close();
    });
    final myIp = await _localIp();
    if (myIp == null) return null;
    return 'http://$myIp:${_agent!.port}';
  }

  Future<void> dispose() async {
    await _agent?.close(force: true);
    _http.close(force: true);
  }

  static Future<String?> _localIp() async {
    try {
      for (final ni in await NetworkInterface.list(
          type: InternetAddressType.IPv4, includeLoopback: false)) {
        for (final a in ni.addresses) {
          if (a.address.startsWith('192.168.') ||
              a.address.startsWith('10.') ||
              a.address.startsWith('172.')) {
            return a.address;
          }
        }
      }
    } catch (_) {}
    return null;
  }
}
