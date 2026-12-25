import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import 'drive.dart' show ScannedFile;
import 'parser.dart';

String randomToken([int bytes = 18]) {
  final r = Random.secure();
  return base64Url.encode(List.generate(bytes, (_) => r.nextInt(256))).replaceAll('=', '');
}

const _mimes = {
  'mp4': 'video/mp4', 'm4v': 'video/mp4', 'mkv': 'video/x-matroska', 'webm': 'video/webm', 'avi': 'video/x-msvideo',
  'mov': 'video/quicktime', 'ts': 'video/mp2t', 'm2ts': 'video/mp2t', 'wmv': 'video/x-ms-wmv', 'mpg': 'video/mpeg',
  'mpeg': 'video/mpeg', 'flv': 'video/x-flv', 'ogv': 'video/ogg', 'vtt': 'text/vtt', 'srt': 'application/x-subrip',
};
String mimeOf(String name) => _mimes[name.split('.').last.toLowerCase()] ?? 'application/octet-stream';

/// De onde um item retransmitido vem. [headers] é chamado a cada pedido, para
/// o acesso ao Drive ser renovado sozinho durante um filme longo.
class RelaySource {
  final Uri uri;
  final Future<Map<String, String>> Function({bool force}) headers;
  final String name;
  final bool subtitle;
  RelaySource(this.uri, this.headers, this.name, {this.subtitle = false});
}

/// O que a página /tv deve tocar.
class TvPageState {
  String? url, subUrl, title;
  bool playing = true;
  double start = 0;
  int version = 0, seekVersion = 0;
  double seekTo = 0;
  double pos = 0, dur = 0;
  bool paused = false, ended = false;
  String? error;
  DateTime lastSeen = DateTime(2000);
  bool get online => DateTime.now().difference(lastSeen) < const Duration(seconds: 6);
}

/// Pequeno servidor dentro do app. Entrega os vídeos do HD para os outros
/// aparelhos e repassa os vídeos do Drive para a TV, por partes.
class LocalServer {
  HttpServer? _server;
  final HttpClient _http = HttpClient()
    ..autoUncompress = false
    ..connectionTimeout = const Duration(seconds: 15);
  final Map<String, RelaySource> _relays = {};
  Map<String, String> roots = {}; // código da pasta -> caminho
  String token = '';

  /// Código anterior, que ainda vale por um tempo depois de uma troca.
  String oldToken = '';
  bool tvEnabled = false;
  final tv = TvPageState();

  int get port => _server?.port ?? 0;
  bool get running => _server != null;

  Future<void> start({int preferred = 8787}) async {
    if (_server != null) return;
    try {
      _server = await HttpServer.bind(InternetAddress.anyIPv4, preferred);
    } on SocketException {
      _server = await HttpServer.bind(InternetAddress.anyIPv4, 0);
    }
    _server!.autoCompress = false;
    _server!.listen((r) => unawaited(_handle(r)), onError: (_) {});
  }

  Future<void> stop() async {
    await _server?.close(force: true);
    _server = null;
  }

  static String rootCode(String path) => sha1.convert(utf8.encode(path.toLowerCase())).toString().substring(0, 8);
  static String encodeId(String id) => base64Url.encode(utf8.encode(id)).replaceAll('=', '');

  String fileUrl(String base, String id, String token, String name) =>
      '$base/f/${encodeId(id)}/${Uri.encodeComponent(token)}/${_safeName(name)}';

  static String _safeName(String name) {
    final ext = name.split('.').last.toLowerCase();
    return 'video.${ext.length <= 4 ? ext : 'mp4'}';
  }

  /// Cria um endereço temporário que repassa [src].
  String addRelay(RelaySource src) {
    if (_relays.length > 40) _relays.remove(_relays.keys.first);
    final id = randomToken();
    _relays[id] = src;
    return '/r/$id/${src.subtitle ? 'legenda.vtt' : _safeName(src.name)}';
  }

  /// Caminho no disco de um arquivo do catálogo, só se estiver dentro de uma
  /// das pastas escolhidas e for vídeo ou legenda.
  File? resolve(String id) {
    final cut = id.indexOf('/');
    if (cut < 0) return null;
    final root = roots[id.substring(0, cut)];
    if (root == null) return null;
    final ext = id.split('.').last.toLowerCase();
    if (!videoExts.contains(ext) && !subExts.contains(ext)) return null;
    final f = File(p.joinAll([root, ...id.substring(cut + 1).split('/')]));
    try {
      final real = f.resolveSymbolicLinksSync();
      final realRoot = Directory(root).resolveSymbolicLinksSync();
      return p.isWithin(realRoot, real) ? File(real) : null;
    } on FileSystemException {
      return null;
    }
  }

  static Future<List<ScannedFile>> scan(Map<String, String> roots) async {
    final out = <ScannedFile>[];
    for (final r in roots.entries) {
      final dir = Directory(r.value);
      // HD externo desligado: erro, para o catálogo não ser esvaziado.
      if (!await dir.exists()) throw FileSystemException('Pasta não encontrada', r.value);
      await for (final e in dir.list(recursive: true, followLinks: false).handleError((_) {})) {
        if (e is! File) continue;
        final ext = p.extension(e.path).replaceFirst('.', '').toLowerCase();
        if (!videoExts.contains(ext) && !subExts.contains(ext)) continue;
        final rel = p.split(p.relative(e.path, from: r.value)).join('/');
        var size = 0;
        try {
          size = await e.length();
        } on FileSystemException {
          continue;
        }
        out.add(ScannedFile('${r.key}/$rel', rel, size));
      }
    }
    return out;
  }

  /// Endereços deste aparelho na rede de casa, os mais prováveis primeiro.
  static Future<List<String>> addresses({String? near}) async {
    final list = <(int, String)>[];
    for (final i in await NetworkInterface.list(type: InternetAddressType.IPv4)) {
      final n = i.name.toLowerCase();
      final virtual = RegExp(r'vethernet|wsl|virtualbox|vmware|docker|vbox|hyper-v|tun|tap|rmnet|ccmni|loopback').hasMatch(n);
      for (final a in i.addresses) {
        final ip = a.address;
        if (ip.startsWith('169.254.')) continue;
        var score = virtual ? 50 : 0;
        if (ip.startsWith('192.168.')) {
          score += 0;
        } else if (ip.startsWith('10.') || ip.startsWith('172.')) {
          score += 5;
        } else {
          score += 20;
        }
        if (near != null && near.contains('.') && ip.substring(0, ip.lastIndexOf('.')) == near.substring(0, near.lastIndexOf('.'))) {
          score = -1;
        }
        list.add((score, ip));
      }
    }
    list.sort((a, b) => a.$1.compareTo(b.$1));
    return [for (final x in list) x.$2];
  }

  Future<void> _handle(HttpRequest req) async {
    final res = req.response;
    try {
      res.headers.set('access-control-allow-origin', '*');
      res.headers.set('access-control-allow-headers', 'range, content-type');
      res.headers.set('access-control-expose-headers', 'content-length, content-range, accept-ranges');
      if (req.method == 'OPTIONS') return;
      final seg = req.uri.pathSegments;
      final head = seg.isEmpty ? '' : seg.first;
      if (head == 'ping') {
        res.write('meu-streaming');
      } else if (head == 'f' && seg.length >= 3) {
        if (seg[2].isEmpty || (seg[2] != token && seg[2] != oldToken)) {
          res.statusCode = 403;
          return;
        }
        final f = resolve(utf8.decode(base64Url.decode(base64Url.normalize(seg[1]))));
        f == null ? res.statusCode = 404 : await _serveFile(req, f);
      } else if (head == 'r' && seg.length >= 2 && _relays.containsKey(seg[1])) {
        final src = _relays[seg[1]]!;
        src.subtitle ? await _serveSubtitle(req, src) : await _relay(req, src);
      } else if ((head == '' || head == 'tv') && tvEnabled) {
        await _tvPage(req, seg.length > 1 ? seg[1] : '');
      } else {
        res.statusCode = 404;
      }
    } catch (_) {
      // A TV fecha a conexão ao avançar o vídeo; isso é normal.
      try {
        res.statusCode = 502;
      } catch (_) {}
    } finally {
      try {
        await res.close();
      } catch (_) {}
    }
  }

  static (int, int)? parseRange(String? h, int size) {
    final m = h == null ? null : RegExp(r'^bytes=(\d*)-(\d*)').firstMatch(h);
    if (m == null || (m[1]!.isEmpty && m[2]!.isEmpty)) return null;
    if (m[1]!.isEmpty) return (max(0, size - int.parse(m[2]!)), size - 1);
    final a = int.parse(m[1]!);
    final b = m[2]!.isEmpty ? size - 1 : min(int.parse(m[2]!), size - 1);
    return (a, b);
  }

  void _mediaHeaders(HttpResponse res, String name) {
    res.headers.set('content-type', mimeOf(name));
    res.headers.set('accept-ranges', 'bytes');
    // Pedidos por Smart TVs com DLNA.
    res.headers.set('transferMode.dlna.org', 'Streaming');
    res.headers.set('contentFeatures.dlna.org',
        'DLNA.ORG_OP=01;DLNA.ORG_CI=0;DLNA.ORG_FLAGS=01700000000000000000000000000000');
  }

  Future<void> _serveFile(HttpRequest req, File f) async {
    final res = req.response;
    final size = await f.length();
    _mediaHeaders(res, f.path);
    final range = parseRange(req.headers.value('range'), size);
    if (range != null && (range.$1 >= size || range.$2 < range.$1)) {
      res.statusCode = 416;
      res.headers.set('content-range', 'bytes */$size');
      return;
    }
    final (a, b) = range ?? (0, size - 1);
    if (range != null) {
      res.statusCode = 206;
      res.headers.set('content-range', 'bytes $a-$b/$size');
    }
    res.contentLength = b - a + 1;
    if (req.method == 'HEAD') return;
    await res.addStream(f.openRead(a, b + 1));
  }

  Future<HttpClientResponse> _open(RelaySource src, String? range, String method, {bool force = false}) async {
    final r = await _http.openUrl(method, src.uri);
    (await src.headers(force: force)).forEach(r.headers.set);
    if (range != null) r.headers.set('range', range);
    final resp = await r.close();
    if (resp.statusCode == 401 && !force) {
      await resp.drain<void>();
      return _open(src, range, method, force: true);
    }
    return resp;
  }

  Future<void> _relay(HttpRequest req, RelaySource src) async {
    final res = req.response;
    // O Drive não responde HEAD com o tamanho; um pedido de 1 byte resolve.
    if (req.method == 'HEAD') {
      final up = await _open(src, 'bytes=0-0', 'GET');
      final total = up.headers.value('content-range')?.split('/').last;
      await up.drain<void>();
      _mediaHeaders(res, src.name);
      if (total != null) res.headers.set('content-length', total);
      return;
    }
    final asked = req.headers.value('range');
    final up = await _open(src, asked, 'GET');
    _mediaHeaders(res, src.name);
    res.statusCode = up.statusCode;
    final cr = up.headers.value('content-range');
    if (cr != null) res.headers.set('content-range', cr);
    if (up.statusCode >= 300) {
      await up.drain<void>();
      return;
    }
    res.contentLength = up.contentLength;
    var pos = cr == null ? 0 : int.parse(RegExp(r'\d+').stringMatch(cr)!);
    final end = up.contentLength < 0 ? -1 : pos + up.contentLength;
    // Se a conexão com o Drive cair no meio, continua do ponto em que parou.
    Stream<List<int>> body() async* {
      var cur = up;
      for (var retries = 0;;) {
        try {
          await for (final c in cur.timeout(const Duration(seconds: 30))) {
            pos += c.length;
            retries = 0;
            yield c;
          }
          if (end < 0 || pos >= end) return;
        } on Exception {
          if (end < 0) rethrow;
        }
        if (++retries > 5) throw const HttpException('conexão perdida');
        await Future.delayed(Duration(milliseconds: 300 * retries));
        try {
          final next = await _open(src, 'bytes=$pos-${end - 1}', 'GET');
          if (next.statusCode == 206) {
            cur = next;
          } else {
            await next.drain<void>();
          }
        } on Exception {
          // tenta de novo
        }
      }
    }

    await res.addStream(body());
  }

  Future<void> _serveSubtitle(HttpRequest req, RelaySource src) async {
    final up = await _open(src, null, 'GET');
    final bytes = await up.fold<BytesBuilder>(BytesBuilder(), (b, c) => b..add(c));
    if (up.statusCode >= 300) {
      req.response.statusCode = up.statusCode;
      return;
    }
    req.response.headers.set('content-type', 'text/vtt; charset=utf-8');
    if (req.method != 'HEAD') req.response.add(utf8.encode(toVtt(bytes.takeBytes())));
  }

  /// SRT vira WebVTT, que é o formato aceito por Chromecast e navegadores.
  static String toVtt(List<int> bytes) {
    String s;
    try {
      s = utf8.decode(bytes);
    } on FormatException {
      s = latin1.decode(bytes); // comum em legendas brasileiras antigas
    }
    s = s.replaceAll('\uFEFF', '').replaceAll('\r\n', '\n').replaceAll('\r', '\n');
    if (s.startsWith('WEBVTT')) return s;
    s = s.replaceAllMapped(RegExp(r'(\d{1,2}:\d{2}:\d{2}),(\d{3})'), (m) => '${m[1]!.padLeft(8, '0')}.${m[2]}');
    return 'WEBVTT\n\n${s.replaceAll(RegExp(r'\{\\[^}]*\}|</?font[^>]*>'), '')}';
  }

  Future<void> _tvPage(HttpRequest req, String action) async {
    final res = req.response;
    if (action == 'state') {
      final q = req.uri.queryParameters;
      tv.lastSeen = DateTime.now();
      if (q['v'] == '${tv.version}') {
        tv.pos = double.tryParse(q['pos'] ?? '') ?? tv.pos;
        final d = double.tryParse(q['dur'] ?? '') ?? 0;
        if (d.isFinite && d > 0) tv.dur = d;
        tv.paused = q['paused'] == '1';
        tv.ended = q['ended'] == '1';
        tv.error = q['err'] == '1' ? 'O navegador da TV não conseguiu abrir este formato de vídeo.' : null;
      }
      res.headers.set('content-type', 'application/json; charset=utf-8');
      res.headers.set('cache-control', 'no-store');
      res.write(jsonEncode({
        'v': tv.version, 'url': tv.url, 'sub': tv.subUrl, 'title': tv.title, 'playing': tv.playing,
        'start': tv.start, 'sv': tv.seekVersion, 'seek': tv.seekTo,
      }));
      return;
    }
    res.headers.set('content-type', 'text/html; charset=utf-8');
    res.write(_tvHtml);
  }

  // JavaScript antigo de propósito: navegadores de TV costumam ser velhos.
  static const _tvHtml = '''<!DOCTYPE html><html lang="pt-BR"><head><meta charset="utf-8"><title>Meu Streaming na TV</title>
<style>html,body{margin:0;height:100%;background:#0b0b0f;color:#fff;font-family:sans-serif;overflow:hidden}
video{position:absolute;left:0;top:0;width:100%;height:100%;background:#000;display:none}
#w{position:absolute;top:38%;width:100%;text-align:center}#w h1{font-size:48px;margin:0 0 16px}#w p{font-size:26px;color:#bbb}
#go{display:none;font-size:28px;padding:16px 36px;background:#e5383b;color:#fff;border:0;border-radius:6px}</style></head><body>
<video id="v" playsinline></video><div id="w"><h1>Meu Streaming</h1><p id="m">TV pronta. Escolha um filme no celular.</p>
<button id="go">Começar</button></div><script>
var v=document.getElementById('v'),w=document.getElementById('w'),m=document.getElementById('m'),go=document.getElementById('go');
var cur=-1,sv=0,start=0,err=0,ended=0;
function play(){var p=v.play();if(p&&p['catch'])p['catch'](function(e){if(e&&e.name=='NotAllowedError'){go.style.display='inline-block';w.style.display='block';m.innerHTML='Aperte OK no controle para começar.';go.focus();}});}
go.onclick=function(){go.style.display='none';w.style.display='none';play();};
v.onloadedmetadata=function(){if(start>0)v.currentTime=start;};v.onended=function(){ended=1;};
v.onerror=function(){if(v.getAttribute('src')){err=1;v.style.display='none';w.style.display='block';m.innerHTML='Esta TV n\\u00e3o abriu este formato de v\\u00eddeo.';}};
function tick(){var x=new XMLHttpRequest();x.open('GET','/tv/state?v='+cur+'&pos='+(v.currentTime||0)+'&dur='+(v.duration||0)+'&paused='+(v.paused?1:0)+'&ended='+ended+'&err='+err+'&_='+(+new Date()));
x.onload=function(){try{var s=JSON.parse(x.responseText);if(s.v!=cur){cur=s.v;sv=s.sv;start=s.start;err=0;ended=0;v.innerHTML='';
if(s.url){if(s.sub){var t=document.createElement('track');t.kind='subtitles';t.src=s.sub;t.srclang='pt';t['default']=true;v.appendChild(t);}
v.src=s.url;v.style.display='block';w.style.display='none';play();}else{v.removeAttribute('src');v.load();v.style.display='none';w.style.display='block';m.innerHTML='TV pronta. Escolha um filme no celular.';}}
else if(s.url&&!err){if(s.sv!=sv){sv=s.sv;v.currentTime=s.seek;}if(go.style.display!='inline-block'&&!ended){if(s.playing&&v.paused)play();if(!s.playing&&!v.paused)v.pause();}}}catch(e){}};x.send();}
setInterval(tick,1000);tick();</script></body></html>''';
}
