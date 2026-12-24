import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import '../../lib/core/local_server.dart' show mimeOf, randomToken;

const _rounds = 100000;

/// Senha embaralhada, para o arquivo não revelar a original.
String hashPassword(String password, String salt) {
  final mac = Hmac(sha256, utf8.encode(password));
  var block = mac.convert([...utf8.encode(salt), 0, 0, 0, 1]).bytes;
  final out = [...block];
  for (var i = 1; i < _rounds; i++) {
    block = mac.convert(block).bytes;
    for (var j = 0; j < out.length; j++) {
      out[j] ^= block[j];
    }
  }
  return base64Url.encode(out);
}

Map<String, String> newPassword(String password) {
  final salt = randomToken();
  return {'sal': salt, 'senha': hashPassword(password, salt)};
}

bool _same(String a, String b) {
  var diff = a.length ^ b.length;
  for (var i = 0; i < min(a.length, b.length); i++) {
    diff |= a.codeUnitAt(i) ^ b.codeUnitAt(i);
  }
  return diff == 0;
}

/// Entrega a página da área de trabalho e liga o navegador ao soquete do Xvnc.
class Tela {
  final Directory pages;
  final String socket;
  final Map<String, dynamic> Function() password;
  Tela(this.pages, this.socket, this.password);

  final _cookie = randomToken(); // muda a cada início
  Future<void> _checking = Future.value();

  Future<HttpServer> start(int port) async {
    final s = await HttpServer.bind(InternetAddress.anyIPv4, port);
    s.listen((r) => unawaited(_handle(r)), onError: (_) {});
    return s;
  }

  /// Uma tentativa por vez, e devagar quando erra, para ninguém testar senhas em massa.
  Future<bool> _login(String? header) async {
    if (header == null || !header.startsWith('Basic ')) return false;
    final before = _checking;
    final done = Completer<void>();
    _checking = done.future;
    await before;
    try {
      final text = utf8.decode(base64.decode(header.substring(6)));
      final saved = password();
      final ok = saved['senha'] is String &&
          _same(hashPassword(text.substring(text.indexOf(':') + 1), saved['sal'] as String), saved['senha'] as String);
      if (!ok) await Future.delayed(const Duration(seconds: 1));
      return ok;
    } on FormatException {
      return false;
    } finally {
      done.complete();
    }
  }

  Future<void> _handle(HttpRequest q) async {
    final r = q.response;
    try {
      final known = q.cookies.any((c) => c.name == 'tela' && _same(c.value, _cookie));
      if (q.uri.path == '/ws') {
        // Outro site aberto no mesmo navegador não pode usar a sessão.
        if (known && q.headers.value('origin') == 'http://${q.headers.value('host')}') return await _bridge(q);
        r.statusCode = 403;
      } else if (known || await _login(q.headers.value('authorization'))) {
        if (!known) {
          r.cookies.add(Cookie('tela', _cookie)
            ..httpOnly = true
            ..sameSite = SameSite.strict
            ..path = '/');
        }
        await _file(q);
      } else {
        r.statusCode = 401;
        r.headers.set('www-authenticate', 'Basic realm="Notebook", charset="UTF-8"');
      }
    } catch (_) {
      try {
        r.statusCode = 500;
      } catch (_) {}
    }
    try {
      await r.close();
    } catch (_) {}
  }

  Future<void> _file(HttpRequest q) async {
    final path = q.uri.path == '/' ? 'index.html' : q.uri.pathSegments.join('/');
    final f = File(p.normalize(p.join(pages.path, path)));
    if (!p.isWithin(pages.path, f.path) || !f.existsSync()) {
      q.response.statusCode = 404;
      return;
    }
    q.response.headers.set('content-type', switch (p.extension(path)) {
      '.html' => 'text/html; charset=utf-8',
      '.js' => 'text/javascript; charset=utf-8',
      _ => mimeOf(path),
    });
    q.response.headers.set('x-frame-options', 'DENY');
    await q.response.addStream(f.openRead());
  }

  Future<void> _bridge(HttpRequest q) async {
    final Socket vnc;
    try {
      vnc = await Socket.connect(InternetAddress(socket, type: InternetAddressType.unix), 0);
    } on SocketException {
      q.response.statusCode = 503;
      await q.response.close();
      return;
    }
    final ws = await WebSocketTransformer.upgrade(q);
    ws.pingInterval = const Duration(seconds: 20);
    unawaited(ws.addStream(vnc).then((_) => ws.close(), onError: (_) => ws.close()));
    await ws.forEach((m) => vnc.add(m as List<int>)).catchError((_) {});
    vnc.destroy();
  }
}
