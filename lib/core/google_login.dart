import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart' show rootBundle;

import 'config.dart';
import 'local_server.dart' show randomToken;

/// Entrar com o Google pelo navegador do aparelho.
///
/// O Google só aceita login em navegador de verdade. Por isso o app serve uma
/// página em `localhost`, que o Firebase já autoriza, e espera a sessão chegar
/// por ela. O endereço tem um código sorteado e só existe neste aparelho.
class GoogleLogin {
  final AppConfig config;
  GoogleLogin(this.config);

  static const _timeout = Duration(minutes: 10);
  HttpServer? _server;
  final _done = Completer<({String uid, String email, String refreshToken})?>();
  final _path = '/entrar/${randomToken()}';

  /// Abre a página com [open] e espera. Nulo se a pessoa cancelar ou demorar.
  Future<({String uid, String email, String refreshToken})?> run(Future<bool> Function(Uri) open) async {
    final server = _server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((r) => unawaited(_handle(r)), onError: (_) {});
    final limit = Timer(_timeout, cancel);
    try {
      if (!await open(Uri.parse('http://localhost:${server.port}$_path'))) {
        throw const FormatException('navegador');
      }
      return await _done.future;
    } finally {
      limit.cancel();
      await server.close();
    }
  }

  void cancel() {
    if (!_done.isCompleted) _done.complete(null);
  }

  Future<void> _handle(HttpRequest q) async {
    final r = q.response;
    try {
      r.headers.set('cache-control', 'no-store');
      r.headers.set('referrer-policy', 'no-referrer');
      if (q.uri.path == '$_path.js') {
        r.headers.contentType = ContentType('text', 'javascript', charset: 'utf-8');
        r.write(await rootBundle.loadString('assets/entrar.js'));
      } else if (q.uri.path != _path) {
        r.statusCode = 404;
      } else if (q.method == 'GET') {
        r.headers.contentType = ContentType.html;
        r.write(_page());
      } else if (q.method == 'POST' && q.headers.value('origin') == 'http://localhost:${_server!.port}' && !_done.isCompleted) {
        final m = jsonDecode(await utf8.decodeStream(q)) as Map;
        final got = (uid: m['uid'] as String, email: (m['email'] as String).toLowerCase(), refreshToken: m['refreshToken'] as String);
        r.write('ok');
        await r.close();
        if (!_done.isCompleted) _done.complete(got);
        return;
      } else {
        r.statusCode = 410;
      }
    } catch (_) {
      try {
        r.statusCode = 400;
      } catch (_) {}
    }
    try {
      await r.close();
    } catch (_) {} // a página foi fechada
  }

  String _page() {
    final emulator = Uri.parse(Endpoints.auth);
    final cfg = jsonEncode({
      'projectId': config.projectId,
      'apiKey': config.apiKey,
      if (emulator.scheme == 'http') 'emulator': emulator.origin,
    }).replaceAll('<', r'\u003c');
    return '''<!doctype html><html lang="pt-BR"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>Meu Streaming</title>
<style>
body{margin:0;min-height:100vh;display:grid;place-items:center;background:#0b0b0f;color:#fff;font:17px/1.5 system-ui,sans-serif}
main{width:min(360px,calc(100vw - 48px));text-align:center}
h1{color:#e5383b;font-size:30px;margin:0 0 24px}
button,a{display:block;box-sizing:border-box;width:100%;padding:14px;border:0;border-radius:6px;background:#fff;color:#1f1f1f;font:600 17px system-ui,sans-serif;text-decoration:none;cursor:pointer}
button:disabled{opacity:.55;cursor:default}
a{background:#e5383b;color:#fff;margin-top:16px}
[hidden]{display:none}
:focus-visible{outline:3px solid #7ab7ff;outline-offset:3px}
p{color:#c9c9d2;min-height:3em}
</style>
<main><h1>Meu Streaming</h1><button id="go" disabled>Continuar com o Google</button><p id="msg" role="status">Você vai escolher a conta em uma janela do Google.</p><a id="back" hidden href="intent://voltar#Intent;scheme=meustreaming;package=br.com.meustreaming.meu_streaming;end">Voltar ao app</a></main>
<script type="application/json" id="cfg">$cfg</script><script src="$_path.js"></script></html>''';
  }
}
