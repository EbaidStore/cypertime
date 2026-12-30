import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'api.dart';
import 'pad_sample.dart';
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/services.dart' show rootBundle, MethodChannel;

/// Links a modded PS4/PS5 over the LOCAL network, exactly the way the PC server does:
/// uploads the plugin + payload over the console's GoldHEN/etaHEN FTP, fixes plugins.ini /
/// config.ini so the lock plugin loads, then launches the payload ELF through the on-console
/// loader port. No PC and no internet needed — only that the phone and the console are on the
/// same Wi-Fi. This is the "phone uploads the payload itself" piece.
class LanLink {
  static const _relayKeyFile = '/data/cybertime/shop-link.id';
  static final Map<String, String> _lastRelayState = {};
  static final Map<String, DateTime> _relayWriters = {};
  static final Map<String, int> _relayOverlay = {};
  static final Map<String, DateTime> _relayOverlayAt = {};
  static const _relayTimeout = Duration(seconds: 3);

  /// Install identity only after the owner has selected and verified his PS4.
  /// Never claim an arbitrary FTP service or a device with the same IP on another LAN.
  static Future<void> prepareRelay(String ip, String key) async {
    if (!privateIp(ip)) throw StateError('عنوان محلي مطلوب');
    final ch = _Ftp(ip, ftpPort('ps4'));
    try {
      await ch.connect(_relayTimeout);
      await ch.mkd('/data/cybertime');
      await ch.store('/data/cybertime/ps4lock.cmd', utf8.encode('1 1 0 0 0\n'), timeout: _relayTimeout);
      await ch._cmd('DELE /data/cybertime/draw_panel', _relayTimeout);
      await ch.store(_relayKeyFile, utf8.encode(key), timeout: _relayTimeout);
      final back = utf8.decode(await ch.read(_relayKeyFile, 128, timeout: _relayTimeout));
      if (back != key) throw StateError('فشل التحقق من هوية الجهاز');
    } finally { ch.close(); }
  }

  /// A LAN transport, not a second timer or a second invoice database.
  /// Only the cloud server can decide which console is allowed to play.
  static Future<void> relayPoll(ShopApi api, Map row, String instance) async {
    final ip = row['ip']?.toString() ?? '';
    final key = row['key']?.toString() ?? '';
    if (!privateIp(ip) || key.isEmpty) return;
    final ch = _Ftp(ip, ftpPort('ps4'));
    bool verified = false;
    try {
      await ch.connect(_relayTimeout);
      final marker = utf8.decode(await ch.read(_relayKeyFile, 128, timeout: _relayTimeout));
      if (marker != key) return;
      verified = true;
      String? state;
      try { state = utf8.decode(await ch.read('/data/cybertime/state.log', 1024, timeout: _relayTimeout)).trim(); } catch (_) {}
      final before = _lastRelayState[key];
      final sample = PadSample.read(before, state);
      if (state != null) { _lastRelayState[key] = state; } else { _lastRelayState.remove(key); }
      final fresh = state != null && before != null && state != before;
      final lockState = !fresh ? null : state!.contains(' locked=1 ') ? 'locked' : state!.contains(' locked=0 ') ? 'unlocked' : null;
      final command = await api.request('/api/relay/${row['id']}/poll', body: {
        'key': key, 'instance': instance, 'online': true,
        'gameLive': fresh, 'state': lockState,
        'overlayRevision': DateTime.now().difference(_relayOverlayAt[key] ?? DateTime.fromMillisecondsSinceEpoch(0)).inSeconds < 60 ? _relayOverlay[key] : null,
        'controllers': sample?.count,
        'multiReady': sample?.ready ?? false,
      }, timeout: const Duration(seconds: 5)) as Map;
      if (command['writer'] != true) { _relayWriters.remove(key); return; }
      _relayWriters[key] = DateTime.now();
      final locked = command['locked'] != false;
      final seq = DateTime.now().millisecondsSinceEpoch;
      // flags=1, field 4 = UTC expiry, understood by the 0.8.2-r1 candidate. Legacy 0.8.2
      // ignores these fields; never claim a client-loss fail-safe for the old binary.
      final leaseUntil = (command['leaseUntil'] as num?)?.toInt() ?? 0;
      await ch.store('/data/cybertime/ps4lock.cmd', utf8.encode('$seq ${locked ? 1 : 0} 0 ${locked ? 0 : leaseUntil} 1\n'), timeout: _relayTimeout);
      // Keep the actual TV bill; only upload when changed to avoid needless redraw/file replacement.
      if (locked) {
        final bill = ((command['billPiastres'] as num? ?? 0) / 100).toStringAsFixed(2);
        await ch.store('/data/cybertime/notify.txt', utf8.encode('لا يوجد وقت - توجه للكاشير · الحساب: $bill ج.م'), timeout: _relayTimeout);
      }
      final overlay = command['overlay'];
      if (overlay is String && overlay.isNotEmpty) {
        await ch.store('/data/cybertime/overlay.bin', base64Decode(overlay), timeout: const Duration(seconds: 10));
        _relayOverlay[key] = (command['overlayRevision'] as num).toInt();
        _relayOverlayAt[key] = DateTime.now();
      }
    } catch (_) {
      // If this client owned the writer and the LAN is still reachable, best-effort lock.
      // A killed client or powered-off PC cannot guarantee this with the legacy PRX.
      final previousWriter = _relayWriters.remove(key);
      if (verified && previousWriter != null && DateTime.now().difference(previousWriter).inSeconds < 15) {
        try { await ch.store('/data/cybertime/ps4lock.cmd', utf8.encode('${DateTime.now().millisecondsSinceEpoch} 1 0 0 0\n'), timeout: _relayTimeout); } catch (_) {}
      }
      if (previousWriter != null && DateTime.now().difference(previousWriter).inSeconds < 15) {
        try { await api.request('/api/relay/${row['id']}/poll', body:{
          'key':key,'instance':instance,'online':false,'gameLive':false
        },timeout:const Duration(seconds:3)); } catch (_) {}
      }
    } finally { ch.close(); }
  }

  // The plugin shipped inside the app; this is the whole payload (no ELF needed on a GoldHEN console).
  // Restrict the existing paired-console protocol to a physical shop route.
  // Never use an internet host or a discovered device as an offline credential.
  static Future<List<String>> shopRoutes() async {
    if (Platform.isAndroid) {
      return await const MethodChannel('cybertime/shop_lan')
          .invokeListMethod<String>('routes') ?? [];
    }
    if (!Platform.isWindows) return [];
    final root = Platform.environment['SystemRoot'];
    if (root == null) return [];
    const script = r"""
Get-NetAdapter -Physical | Where-Object Status -eq 'Up' | ForEach-Object {
  $c = Get-NetIPConfiguration -InterfaceIndex $_.ifIndex
  if ($c.IPv4DefaultGateway) {
    foreach ($ip in $c.IPv4Address) {
      Write-Output "$($ip.IPAddress)|$($ip.PrefixLength)|$($c.IPv4DefaultGateway[0].NextHop)"
    }
  }
}
""";
    final p=await Process.start('$root\\System32\\WindowsPowerShell\\v1.0\\powershell.exe',
      ['-NoProfile','-NonInteractive','-Command',script]);
    unawaited(p.stderr.drain<void>());
    try {return await p.stdout.transform(utf8.decoder).transform(const LineSplitter())
      .toList().timeout(const Duration(seconds:10));}
    finally {p.kill();}
  }

  static String? directSource(String route,String ip) {
    final fields=route.split('|');
    if(fields.length!=3 || !privateIp(ip) || !privateIp(fields[0]) || !privateIp(fields[2]) ||
        ip==fields[0] || ip==fields[2])return null;
    final n=int.tryParse(fields[1])??0;
    if(n<8 || n>30)return null;
    int subnet(String s)=>s.split('.').fold<int>(0,(a,b)=>(a<<8)+int.parse(b))>>(32-n);
    return subnet(ip)==subnet(fields[0]) && subnet(fields[2])==subnet(ip) ? fields[0] : null;
  }

  static Future<String> pairedLocal(Map link,String source,{int? unlockUntil}) async {
    final ip=link['ip'] as String, key=link['key'] as String;
    if(!privateIp(ip) || !privateIp(source) || !RegExp(r'^[a-fA-F0-9]{48}$').hasMatch(key))
      throw const FormatException('هوية الربط ناقصة');
    const t=Duration(seconds:2);
    final ch=_Ftp(ip,ftpPort('ps4'),source);
    try{
      await ch.connect(t);
      if(utf8.decode(await ch.read(_relayKeyFile,128,timeout:t))!=key)
        throw const FormatException('هوية جهاز المحل مختلفة');
      if(unlockUntil!=null){
        final lock=unlockUntil==0;
        final idle=unlockUntil<0;
        final seq=DateTime.now().millisecondsSinceEpoch;
        await ch.store('/data/cybertime/ps4lock.cmd',
          utf8.encode(idle?'$seq 0 0 0 0\n':'$seq ${lock?1:0} 0 $unlockUntil 1\n'),timeout:t);
      }
      try {return utf8.decode(await ch.read('/data/cybertime/state.log',1024,timeout:t)).trim();}
      catch(_){return '';}
    } finally {ch.close();}
  }

  static const _elfPs4 = 'assets/payload/playtime_guard.elf';
  static const _elfPs5 = 'assets/payload/playtime_guard_ps5.elf';
  static const elfRemote = '/data/playtime-guard/playtime_guard.elf';
  static List<int> loaderPorts(String type) => type == 'ps5' ? const [9021] : const [9090, 9021];
  static const _prx = 'assets/payload/cybertime_input.prx';

  // Fixed remote paths on the console (same as the server uses).
  static const pluginRemote = '/data/GoldHEN/plugins/cybertime_input.prx';
  static const guardPluginRemote = '/data/GoldHEN/plugins/cybertime_guard.prx';
  static const pluginsIni = '/data/GoldHEN/plugins.ini';
  static const configIni = '/data/GoldHEN/config.ini';
  // GoldHEN loads plugins listed under this process section into the always-running shell. Kept for the
  // plugins.ini cleaner below, which drops any stray guard entry an older build may have left there.
  static const shellSection = 'SceShellCore';

  static int ftpPort(String type) => type == 'ps5' ? 1337 : 2121;

  final void Function(String step)? onStep;
  LanLink({this.onStep});
  void _say(String s) => onStep?.call(s);

  static bool privateIp(String ip) {
    final parts = ip.split('.').map(int.tryParse).toList();
    if (parts.length != 4 || parts.any((n) => n == null || n < 0 || n > 255)) return false;
    if (parts[3] == 0 || parts[3] == 255) return false;
    return parts[0] == 10 || (parts[0] == 192 && parts[1] == 168) ||
        (parts[0] == 172 && parts[1]! >= 16 && parts[1]! <= 31);
  }

  /// Full link: upload plugin + payload, fix the GoldHEN config, and launch the payload.
  Future<LinkResult> linkDevice({
    required String ip,
    String type = 'ps4',
    Duration timeout = const Duration(seconds: 25),
    bool pluginOnly = false,
  }) async {
    if (!privateIp(ip) || !['ps4', 'ps5'].contains(type)) return LinkResult(false, 'اختار جهاز داخل شبكة المحل الخاصة');
    if (pluginOnly) return _installPluginOnly(ip, type, timeout);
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
        if (type == 'ps4') {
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
        }
        _say('برفع البايلود…');
        await ch.mkd('/data/playtime-guard');
        await ch.store(elfRemote, elf);
      } finally {
        ch.close();
      }

      _say('بفحص الخدمة الموجودة…');
      final existing = await verify(ip, type);
      if (existing != null) return LinkResult(true, null, token: existing);
      _say('بشغّل البايلود…');
      final launched = await _launch(ip, elf, type, timeout);
      if (!launched.ok) return LinkResult(false, launched.error);

      _say('بنتأكد إن الخدمة اشتغلت والتوكن صالح…');
      final deadline = DateTime.now().add(const Duration(seconds: 35));
      do {
        final token = await verify(ip, type);
        if (token != null) {
          _say('الخدمة ردت بنجاح؛ باقي تفعيل السيرفر');
          return LinkResult(true, null, loaderPort: launched.port, token: token);
        }
        await Future<void>.delayed(const Duration(seconds: 2));
      } while (DateTime.now().isBefore(deadline));
      return LinkResult(false, 'الملف اتبعت لكن البايلود لم يرد على فحص الحالة. راجع إصدار النظام واللودر.');
    } on SocketException catch (e) {
      return LinkResult(false, 'مش قادر أوصل للجهاز: ${e.message}');
    } on TimeoutException {
      return LinkResult(false, 'الجهاز مش بيرد — اتأكد إنه شغّال و FTP مفعّل');
    } catch (e) {
      return LinkResult(false, 'خطأ في الربط: $e');
    }
  }

  Future<LinkResult> _installPluginOnly(String ip, String type, Duration timeout) async {
    if (!privateIp(ip) || !['ps4', 'ps5'].contains(type)) return LinkResult(false, 'اختار جهاز داخل شبكة المحل الخاصة');
    if (type != 'ps4') return LinkResult(false, 'البلجن المحلي خاص بـ PS4؛ اربط PS5 بالسيرفر باستخدام البايلود.');
    try {
      final prx = (await rootBundle.load(_prx)).buffer.asUint8List();
      // The plugin IS the whole solution: cybertime_input.prx reads /data/cybertime/ps4lock.cmd over FTP and
      // reads command files in-game. No ELF is needed for this experimental mode.
      // The cashier must remain active for the local timer; installation alone is not a live control test.
      if (prx.length < 4096) {
        return LinkResult(false, 'ملف البلجن ناقص في التطبيق — أعِد بناء التطبيق');
      }

      final ch = _Ftp(ip, ftpPort(type));
      _say('بتصل بالجهاز على الشبكة…');
      await ch.connect(timeout);
      String? iniBack;
      try {
        _say('برفع بلجن سيبر تايم…');
        await ch.mkd('/data');
        await ch.mkd('/data/GoldHEN');
        await ch.mkd('/data/GoldHEN/plugins');
        await ch.store(pluginRemote, prx);

        _say('بظبط إعدادات GoldHEN…');
        final iniNow = await _tryRead(ch, pluginsIni);
        await ch.store(pluginsIni, utf8.encode(mergePluginsIni(iniNow)));
        final cfgNow = await _tryRead(ch, configIni);
        if (cfgNow != null) {
          await ch.store(configIni, utf8.encode(enablePluginLoader(cfgNow)));
        }

        _say('بجهّز مجلد التحكم…');
        await ch.mkd('/data/cybertime');

        _say('بتأكد من التثبيت…');
        iniBack = await _tryRead(ch, pluginsIni);
      } finally {
        ch.close();
      }

      // Verify the config now lists our plugin under [default] — that is all the console needs. The plugin
      // loads into the next game by itself and starts writing its heartbeat; the device shows "live" the
      // moment a game is open. Control (open/lock time) then works purely through the command files.
      final installed = iniBack != null &&
          iniBack.toLowerCase().contains(pluginRemote.toLowerCase());
      if (installed) {
        _say('تم تثبيت البلجن؛ افتح لعبة لفحص النبضة');
        return LinkResult(true, null);
      }
      return LinkResult(
          false, 'البلجن اترفع بس التأكيد من plugins.ini فشل — جرّب تاني');
    } on SocketException catch (e) {
      return LinkResult(false, 'مش قادر أوصل للجهاز: ${e.message}');
    } on TimeoutException {
      return LinkResult(false,
          'الجهاز مش بيرد — اتأكد إنه شغّال و FTP مفعّل (بورت ${ftpPort(type)})');
    } catch (e) {
      return LinkResult(false, 'خطأ في الربط: $e');
    }
  }

  Future<String?> verify(String ip, String type) async {
    final token = await LocalConsole.readToken(ip, type: type);
    if (token == null) return null;
    final console = LocalConsole(ip: ip, token: token);
    try {
      final status = await console.status();
      return status['state'] is String && status['deviceName'] is String ? token : null;
    } catch (_) { return null; }
    finally { await console.dispose(); }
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
        await s.flush().timeout(timeout);
        await s.close().timeout(timeout);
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
  /// plugins, excluding obsolete CyberTime test/guard entries and malformed paths.
  static String mergePluginsIni(String? existing, {bool withGuard = false}) {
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
      if (path.toLowerCase() == pluginRemote.toLowerCase()) continue;
      // The guard is re-added under the shell section below; never leave it under [default] or elsewhere
      // (that would spawn a daemon inside every game).
      if (path.toLowerCase() == guardPluginRemote.toLowerCase()) continue;
      if (!cur.any((x) => x.toLowerCase() == path.toLowerCase())) cur.add(path);
    }
    // The persistent guard daemon loads into the always-running shell process so it runs from boot.
    if (withGuard) {
      MapEntry<String, List<String>>? shell;
      for (final s in sections) {
        if (s.key.toLowerCase() == '[$shellSection]'.toLowerCase()) {
          shell = s;
          break;
        }
      }
      if (shell == null) {
        shell = MapEntry('[$shellSection]', <String>[]);
        sections.add(shell);
      }
      if (!shell.value
          .any((x) => x.toLowerCase() == guardPluginRemote.toLowerCase())) {
        shell.value.insert(0, guardPluginRemote);
      }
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
  /// Installed successfully, but the control daemon is not live yet — the persistent guard plugin will
  /// start it on the next console reboot. The UI should ask the user to restart the console once.
  final bool needsReboot;
  /// The console auth token, when the daemon is already live (connected immediately, no reboot needed).
  final String? token;
  LinkResult(this.ok, this.error,
      {this.loaderPort, this.needsReboot = false, this.token});
}

/// Minimal FTP client (control + passive data), enough for STOR / RETR / MKD against
/// GoldHEN's and etaHEN's FTP servers.
class _Launch {
  final bool ok;
  final int? port;
  final String? error;
  _Launch(this.ok, this.port, this.error);
}

class _Ftp {
  final String host;
  final int port;
  late Socket _ctrl;
  final List<int> _buf = [];
  StreamSubscription<Uint8List>? _sub;
  final List<String> _pending = [];
  Completer<void>? _wake;

  final String? source;
  _Ftp(this.host, this.port,[this.source]);

  Future<void> connect(Duration timeout) async {
    _ctrl = await Socket.connect(host, port, sourceAddress: source, timeout: timeout);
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
    return Socket.connect(host, p, sourceAddress: source, timeout: timeout);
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
    try {
      d.add(bytes);
      await d.flush().timeout(timeout);
      await d.close().timeout(timeout);
      await _finish(timeout);
    } finally { d.destroy(); }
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
    try {
      await for (final chunk in d.timeout(timeout)) {
        out.addAll(chunk);
        if (out.length > limit) throw const FormatException('FTP file too large');
      }
      await _finish(timeout);
    } finally { d.destroy(); }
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
  final String deviceName;
  final num hourlyRate;
  final HttpClient _http = HttpClient()..connectionTimeout = const Duration(seconds: 8);
  HttpServer? _agent;
  Map<String, dynamic> _cachedStatus = const {};
  int _overlayRev = 1;
  String? _lastPanelKey;

  // ---- Competitor-style file control (the way Waqtak works: no daemon, no elfldr, no control port).
  // The in-game plugin (cybertime_input.prx) reads these files over FTP and enforces them. The TIMER
  // lives here in the app; when it runs out we just write "locked". Enabled with fileMode:true. ----
  int _seq = 0;            // ps4lock.cmd sequence; the plugin reloads when it changes
  Timer? _tick;            // local countdown; writes "locked" when time is up
  DateTime? _end;          // when the current session ends
  bool _paused = false;
  int _pausedRemaining = 0;
  String? _lastHb;        // last heartbeat counter seen (to tell the plugin is live)
  int _billPiastres = 0;   // amount owed (piastres) to show on the locked panel until the cashier clears it

  // The console shows the panel whenever it is NOT running with time left. The key changes when the
  // panel content should change, so the payload re-fetches only then (0 = clear, play the game).
  String? _panelKey() {
    final st = _cachedStatus;
    final state = '${st['state'] ?? 'idle'}';
    final remaining = (st['remainingSeconds'] as num?)?.toInt() ?? 0;
    if (state == 'running' && remaining > 0) return null;
    return state;
  }

  int _overlayRevForState() {
    final key = _panelKey();
    if (key == null) return 0;
    if (key != _lastPanelKey) {
      _overlayRev++;
      _lastPanelKey = key;
    }
    return _overlayRev;
  }

  final bool fileMode; // true = control via FTP files (Waqtak-style), no daemon/token needed
  final String type;   // 'ps4' or 'ps5' (picks the FTP port for file control)

  LocalConsole(
      {required this.ip,
      this.token = '',
      this.port = 34288,
      this.deviceName = '',
      this.hourlyRate = 0,
      this.type = 'ps4',
      this.fileMode = false});

  static const _tokenFile = '/data/playtime-guard/lan.json';

  /// Read the console's auth token over FTP (the payload wrote it on first boot).
  static Future<String?> readToken(String ip, {String type = 'ps4'}) async {
    if (!LanLink.privateIp(ip)) return null;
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
    final text = await utf8.decoder.bind(res).join().timeout(const Duration(seconds: 10));
    final j = text.isEmpty ? <String, dynamic>{} : jsonDecode(text);
    if (res.statusCode >= 400) {
      throw Exception((j is Map && j['error'] != null)
          ? '${j['error']}'
          : 'HTTP ${res.statusCode}');
    }
    return (j is Map) ? j.cast<String, dynamic>() : <String, dynamic>{};
  }

  // ===== file-based control (fileMode): write the files the in-game plugin reads over FTP =====
  static const _cmdFile = '/data/cybertime/ps4lock.cmd';
  static const _hbFile = '/data/cybertime/heartbeat';
  static const _notifyFile = '/data/cybertime/notify.txt';

  static const _overlayFile = '/data/cybertime/overlay.bin';

  // ps4lock.cmd = "seq locked mode seconds flags"  (the plugin reloads it when seq changes).
  Future<void> _writeCmd(bool locked, int seconds) async {
    if (type != 'ps4' || !LanLink.privateIp(ip)) throw StateError('عنوان جهاز محلي مطلوب');
    final ch = _Ftp(ip, LanLink.ftpPort(type));
    try {
      await ch.connect(const Duration(seconds: 8));
      await ch.mkd('/data/cybertime');
      _seq++;
      await ch.store(_cmdFile,
          utf8.encode('$_seq ${locked ? 1 : 0} 0 $seconds 0\n'));
    } finally {
      ch.close();
    }
    // When locked, make sure the matching panel (no-time / paused) is on disk for the plugin to draw.
    if (locked) {
      try {
        await _pushOverlay();
      } catch (_) {}
    }
  }

  Future<void> _writeNotifyFile(String text) async {
    if (type != 'ps4' || !LanLink.privateIp(ip)) throw StateError('عنوان جهاز محلي مطلوب');
    final ch = _Ftp(ip, LanLink.ftpPort(type));
    try {
      await ch.connect(const Duration(seconds: 8));
      await ch.mkd('/data/cybertime');
      await ch.store(_notifyFile, utf8.encode(text));
    } finally {
      ch.close();
    }
  }

  // Build the on-screen panel (CTO1) for the current file-mode state and upload it to overlay.bin.
  // The plugin draws it only while locked, so uploading it is harmless while playing.
  Future<void> _pushOverlay() async {
    if (type != 'ps4' || !LanLink.privateIp(ip)) throw StateError('عنوان جهاز محلي مطلوب');
    final rem = _remainingSec();
    _cachedStatus = {
      'state': _paused ? 'paused' : (rem > 0 ? 'running' : 'idle'),
      'remainingSeconds': rem,
      'deviceName': deviceName,
      'billPiastres': _billPiastres,
    };
    final bytes = await _overlayBytes();
    if (bytes == null) return; // playing with time: nothing to draw
    final ch = _Ftp(ip, LanLink.ftpPort(type));
    try {
      await ch.connect(const Duration(seconds: 8));
      await ch.mkd('/data/cybertime');
      await ch.store(_overlayFile, bytes);
    } finally {
      ch.close();
    }
  }

  /// Put the default "no time" panel on the console right after linking, so the first locked game shows it.
  Future<void> ensureOverlay() => fileMode ? _pushOverlay() : Future.value();

  /// Local-agent enforcement: push, directly over FTP, the lock state the shop's session records dictate —
  /// no local timer. locked => controller frozen + bill/"no time" panel; unlocked => play with `seconds`
  /// left. This is how each console is driven locally with NO server in the control path: the app runs on
  /// the shop LAN and can reach the PS4, while the cloud can't. Called every refresh cycle and on
  /// start/stop so a console locks by default and unlocks only while a paid session is running.
  Future<void> agentApply(
      {required bool locked, int seconds = 0, int billPiastres = 0}) async {
    if (type != 'ps4' || !LanLink.privateIp(ip)) throw StateError('التحكم المحلي مخصص لـ PS4 داخل شبكة المحل');
    final before = await _readPluginFile(ip, '/data/cybertime/state.log');
    _paused = false;
    _billPiastres = billPiastres;
    _end = locked ? null : DateTime.now().add(Duration(seconds: seconds));
    final ch = _Ftp(ip, LanLink.ftpPort(type));
    try {
      await ch.connect(const Duration(seconds: 6));
      await ch.mkd('/data/cybertime');
      _seq = DateTime.now().millisecondsSinceEpoch;
      await ch.store(_cmdFile,
          utf8.encode('$_seq ${locked ? 1 : 0} 0 $seconds 0\n'));
    } finally {
      ch.close();
    }
    if (locked) {
      try { await _pushOverlay(); } catch (_) {}
    }
    final desired = 'locked=${locked ? 1 : 0}';
    final command = 'cmd=${locked ? 1 : 0}';
    for (int attempt = 0; attempt < 3; attempt++) {
      await Future<void>.delayed(const Duration(milliseconds: 750));
      final after = await _readPluginFile(ip, '/data/cybertime/state.log');
      if (after != null && after != before) {
        final fields = after.split(RegExp(r'\s+'));
        if (fields.contains(desired) && fields.contains(command)) return;
      }
    }
    // On failed unlock, attempt to restore a locked state before surfacing an error.
    if (!locked) {
      try { await _writeCmd(true, 0); } catch (_) {}
    }
    throw StateError('البلجن لم يؤكد حالة القفل؛ افتح لعبة وراجع الشبكة');
  }

  int _remainingSec() {
    if (_paused) return _pausedRemaining;
    if (_end == null) return 0;
    final r = _end!.difference(DateTime.now()).inSeconds;
    return r > 0 ? r : 0;
  }

  void _startTick() {
    _tick?.cancel();
    _tick = Timer.periodic(const Duration(seconds: 1), (_) async {
      if (_paused || _end == null) return;
      if (DateTime.now().isAfter(_end!)) {
        _end = null;
        _tick?.cancel();
        try {
          await _writeCmd(true, 0); // time is up -> lock
        } catch (_) {}
      }
    });
  }

  static Future<String?> _readPluginFile(String ip, String file) async {
    if (!LanLink.privateIp(ip)) return null;
    final ftp = _Ftp(ip, LanLink.ftpPort('ps4'));
    try {
      await ftp.connect(const Duration(seconds: 4));
      final data = await ftp.read(file, 2048, timeout: const Duration(seconds: 4));
      return utf8.decode(data, allowMalformed: true).trim();
    } catch (_) { return null; } finally { ftp.close(); }
  }

  static Future<bool> probePlugin(String ip) async {
    final first = await _readPluginFile(ip, _hbFile);
    if (first == null || first.isEmpty) return false;
    await Future<void>.delayed(const Duration(milliseconds: 1200));
    final next = await _readPluginFile(ip, _hbFile);
    return next != null && next.isNotEmpty && next != first;
  }

  // A stale heartbeat file does not prove the plugin is running.
  Future<bool> _heartbeatAlive() async {
    if (type != 'ps4') return false;
    final next = await _readPluginFile(ip, _hbFile);
    final live = next != null && next.isNotEmpty && _lastHb != null && next != _lastHb;
    _lastHb = next;
    return live;
  }

  Future<Map<String, dynamic>> status() async {
    if (fileMode) {
      final alive = await _heartbeatAlive();
      final rem = _remainingSec();
      final state = _paused ? 'paused' : (rem > 0 ? 'running' : 'idle');
      _cachedStatus = {
        'ok': true,
        'service': 'file',
        'state': state,
        'remainingSeconds': rem,
        'deviceName': deviceName,
        'pluginLive': alive,
      };
      return _cachedStatus;
    }
    final s = await _send('GET', '/api/status');
    _cachedStatus = s;
    return s;
  }

  Future<void> setName(String name) =>
      fileMode ? Future.value() : _send('POST', '/api/device', {'name': name});

  /// Tell the payload to heartbeat to [agentUrl] (this phone) so the lease stays alive.
  Future<void> pairAgent(String agentUrl, {int intervalMs = 2000}) async {
    final reply = await _send('POST', '/api/agent', {'enabled': true, 'url': agentUrl, 'intervalMs': intervalMs});
    if (reply['ok'] != true) throw Exception('الجهاز لم يؤكد تفعيل الاتصال');
  }

  Future<void> startSession(int minutes) {
    if (fileMode) {
      _paused = false;
      _end = DateTime.now().add(Duration(minutes: minutes));
      _startTick();
      return _writeCmd(false, minutes * 60);
    }
    return _send('POST', '/api/session/start',
        {'mode': 'session', 'scope': 'session', 'minutes': minutes, 'leaseSeconds': 300});
  }

  Future<void> extend(int minutes) {
    if (fileMode) {
      _end = (_end ?? DateTime.now()).add(Duration(minutes: minutes));
      if (_paused) {
        _pausedRemaining += minutes * 60;
        return Future.value();
      }
      return _writeCmd(false, _remainingSec());
    }
    return _send('POST', '/api/session/extend', {'minutes': minutes});
  }

  Future<void> pause() {
    if (fileMode) {
      if (!_paused) {
        _pausedRemaining = _remainingSec();
        _paused = true;
        _tick?.cancel();
      }
      return _writeCmd(true, 0);
    }
    return _send('POST', '/api/session/pause', {});
  }

  Future<void> resume() {
    if (fileMode) {
      if (_paused) {
        _paused = false;
        _end = DateTime.now().add(Duration(seconds: _pausedRemaining));
        _startTick();
      }
      return _writeCmd(false, _remainingSec());
    }
    return _send('POST', '/api/session/resume', {});
  }

  Future<void> stop() {
    if (fileMode) {
      _end = null;
      _paused = false;
      _tick?.cancel();
      return _writeCmd(true, 0);
    }
    return _send('POST', '/api/session/stop', {'powerAction': 'none'});
  }

  Future<void> notify(String text) =>
      fileMode ? _writeNotifyFile(text) : _send('POST', '/api/notify', {'text': text});

  /// Run a tiny HTTP endpoint the payload heartbeats to, renewing the lease (dead-man switch).
  /// Returns the agent URL to hand to [pairAgent]. Keeps the console locked-safe if the phone leaves.
  Future<String?> startAgentServer({int leaseSeconds = 300}) async {
    _agent = await HttpServer.bind(InternetAddress.anyIPv4, 0, shared: true);
    _agent!.listen((req) async {
      try {
        final path = req.uri.path;
        if (req.method == 'GET' && path == '/console/overlay') {
          // The console's plugin fetches the bill/lock panel from here and draws it on screen.
          final bytes = await _overlayBytes();
          if (bytes == null) {
            req.response.statusCode = 204; // nothing to show (a session is running)
          } else {
            req.response.statusCode = 200;
            req.response.headers.contentType =
                ContentType('application', 'octet-stream');
            req.response.add(bytes);
          }
        } else {
          // Heartbeat (POST /console/events): the console reports its state in the body. Read it,
          // renew the lease, and tell the console the current panel revision so it fetches the
          // overlay when (and only when) the panel changed. overlayRev 0 = clear it (game plays).
          try {
            final bodyText = await utf8.decoder.bind(req).join();
            if (bodyText.isNotEmpty) {
              final b = jsonDecode(bodyText);
              if (b is Map) _cachedStatus = b.cast<String, dynamic>();
            }
          } catch (_) {}
          req.response.headers.contentType = ContentType.json;
          req.response.write(jsonEncode({
            'ok': true,
            'leaseSeconds': leaseSeconds,
            'intervalMs': 2000,
            'overlayRev': _overlayRevForState(),
          }));
        }
      } catch (_) {}
      await req.response.close();
    });
    final myIp = await _localIp();
    if (myIp == null) return null;
    return 'http://$myIp:${_agent!.port}';
  }

  /// Build the on-screen panel (bill / "go to the cashier" / "no time") as a CTO1 image the
  /// console's plugin draws, from the last known session state. Returns null when a session is
  /// running with time left (the game should play with nothing drawn over it).
  Future<Uint8List?> _overlayBytes() async {
    final st = _cachedStatus;
    final state = '${st['state'] ?? 'idle'}';
    final remaining = (st['remainingSeconds'] as num?)?.toInt() ?? 0;
    if (state == 'running' && remaining > 0) return null;

    final sub = deviceName.isEmpty ? null : deviceName;
    // Amount owed (piastres) that the app/server wants shown until the cashier clears it.
    final billP = (st['billPiastres'] as num?)?.toInt() ?? 0;
    String? total;
    if (billP > 0) {
      final egp = billP / 100;
      final s = (billP % 100 == 0) ? egp.toStringAsFixed(0) : egp.toStringAsFixed(2);
      total = '$s ج.م';
    }
    String title, msg;
    if (state == 'paused') {
      title = 'الوقت متوقف مؤقتًا';
      msg = total != null
          ? 'ادفع الحساب عند الكاشير لاستكمال اللعب'
          : 'لاستكمال اللعب، توجّه إلى الكاشير';
    } else if (total != null) {
      title = 'انتهى الوقت';
      msg = 'ادفع الحساب عند الكاشير لاستكمال اللعب';
    } else {
      title = 'لا يوجد وقت';
      msg = 'لفتح الوقت، توجّه إلى الكاشير';
    }
    return buildOverlayCto1(
        title: title, subtitle: sub, message: msg, total: total);
  }

  Future<void> dispose() async {
    _tick?.cancel();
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

/// Render the shop panel (title, device, message, optional total) and encode it as CTO1 — the exact
/// run-length format the console plugin reads and draws over the game (header "CTO1" + width/height +
/// design-width 1920, then RLE records of count(u16) + BGRA value(u32); 0 = transparent).
Future<Uint8List> buildOverlayCto1(
    {required String title,
    String? subtitle,
    required String message,
    String? total}) async {
  const w = 700;
  final hasSub = subtitle != null && subtitle.isNotEmpty;
  final hasTotal = total != null && total.isNotEmpty;
  var h = 150; // badge + title
  if (hasSub) h += 34;
  if (hasTotal) h += 112;
  h += 58; // message
  h += 26; // bottom padding

  const bg = ui.Color(0xFF0B1326), bg2 = ui.Color(0xFF16254A);
  const accent = ui.Color(0xFF3B82F6);
  const text = ui.Color(0xFFF1F5FF), dim = ui.Color(0xFFA7B8DC);
  const alert = ui.Color(0xFFE4443A), gold = ui.Color(0xFFFFC24B);
  const goldInk = ui.Color(0xFF241A04);

  final rec = ui.PictureRecorder();
  final canvas = ui.Canvas(rec);
  final rect = ui.Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble());
  final rr = ui.RRect.fromRectAndRadius(rect, const ui.Radius.circular(22));
  canvas.drawRRect(
      rr,
      ui.Paint()
        ..shader = ui.Gradient.linear(
            const ui.Offset(0, 0), ui.Offset(0, h.toDouble()), [bg2, bg]));
  canvas.save();
  canvas.clipRRect(rr);
  canvas.drawRect(ui.Rect.fromLTWH(0, 0, w.toDouble(), 7),
      ui.Paint()..color = (hasTotal ? gold : accent));
  canvas.restore();
  canvas.drawRRect(
      ui.RRect.fromRectAndRadius(rect.deflate(2), const ui.Radius.circular(20)),
      ui.Paint()
        ..color = accent
        ..style = ui.PaintingStyle.stroke
        ..strokeWidth = 3);

  void line(String s, double y, double size, ui.Color color, bool bold,
      {double? boxWidth}) {
    final bw = boxWidth ?? (w.toDouble() - 60);
    final pb = ui.ParagraphBuilder(ui.ParagraphStyle(
        textAlign: ui.TextAlign.center,
        textDirection: ui.TextDirection.rtl,
        fontSize: size,
        fontWeight: bold ? ui.FontWeight.w800 : ui.FontWeight.w500))
      ..pushStyle(ui.TextStyle(color: color))
      ..addText(s);
    final p = pb.build()..layout(ui.ParagraphConstraints(width: bw));
    canvas.drawParagraph(p, ui.Offset((w - bw) / 2, y));
  }

  // Alert badge: a filled circle with "!" (gold when there's a bill to pay, red otherwise).
  canvas.drawCircle(ui.Offset(w / 2, 58), 31,
      ui.Paint()..color = (hasTotal ? gold : alert));
  line('!', 34, 42, (hasTotal ? goldInk : text), true);

  var y = 102.0;
  line(title, y, 36, text, true);
  y += 50;
  if (hasSub) {
    line(subtitle, y, 20, dim, false);
    y += 34;
  }
  if (hasTotal) {
    final boxW = w - 140.0;
    const boxH = 92.0;
    final br = ui.RRect.fromRectAndRadius(
        ui.Rect.fromLTWH((w - boxW) / 2, y, boxW, boxH),
        const ui.Radius.circular(16));
    canvas.drawRRect(br, ui.Paint()..color = gold);
    line('المطلوب دفعه', y + 14, 19, goldInk, false, boxWidth: boxW);
    line(total, y + 40, 38, goldInk, true, boxWidth: boxW);
    y += boxH + 22;
  }
  line(message, y, 23, dim, false);

  final img = await rec.endRecording().toImage(w, h);
  final bd = await img.toByteData(format: ui.ImageByteFormat.rawRgba);
  final rgba = bd!.buffer.asUint8List();

  final out = BytesBuilder();
  final head = ByteData(12)
    ..setUint8(0, 0x43) // C
    ..setUint8(1, 0x54) // T
    ..setUint8(2, 0x4F) // O
    ..setUint8(3, 0x31) // 1
    ..setUint16(4, w, Endian.little)
    ..setUint16(6, h, Endian.little)
    ..setUint16(8, 1920, Endian.little);
  out.add(head.buffer.asUint8List());

  var count = 0, run = 0;
  void flush() {
    if (count == 0) return;
    final r = ByteData(6)
      ..setUint16(0, count, Endian.little)
      ..setUint32(2, run, Endian.little);
    out.add(r.buffer.asUint8List());
    count = 0;
  }

  final px = w * h;
  for (var i = 0; i < px; i++) {
    final o = i * 4;
    final a = rgba[o + 3];
    final v = a < 128
        ? 0
        : (rgba[o + 2] | (rgba[o + 1] << 8) | (rgba[o] << 16) | (0xFF << 24));
    if (count > 0 && (v != run || count == 0xFFFF)) flush();
    run = v;
    count++;
  }
  flush();
  return out.toBytes();
}
