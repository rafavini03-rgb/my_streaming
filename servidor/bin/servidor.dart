// Servidor do Meu Streaming para Linux, sem telas.
//
// Faz a parte do app que só importa no computador dos filmes: serve os vídeos,
// registra o endereço no acervo e cataloga os arquivos novos.
// ignore_for_file: avoid_relative_lib_imports
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

import '../../lib/core/config.dart';
import '../../lib/core/drive.dart' show ScannedFile;
import '../../lib/core/firebase.dart';
import '../../lib/core/local_server.dart';
import '../../lib/core/models.dart';
import '../../lib/core/parser.dart' show videoExts;
import '../../lib/core/sync.dart';
import '../../lib/core/tmdb.dart';
import '../../lib/core/versions.dart';
import 'tela.dart';

const version = '1.2.2';
final _env = Platform.environment;
final _dir = Directory(_env['MS_DATA'] ?? '/var/lib/meu-streaming');
final _conf = File(_env['MS_CONF'] ?? '/etc/meu-streaming.conf');
final _tick = Duration(seconds: int.parse(_env['MS_TICK'] ?? '60'));
final _port = int.tryParse(_env['MS_PORTA'] ?? '');
final _config = AppConfig.builtin ?? AppConfig.fromCode(_env['MS_CONFIG'] ?? '')!;

Future<void> main(List<String> args) async {
  try {
    await _run(args);
  } on FileSystemException catch (e) {
    stderr.writeln('Erro: ${e.message}: ${e.path} (${e.osError?.message})');
    exit(1);
  }
}

Future<void> _run(List<String> args) async {
  switch (args.firstOrNull) {
    case 'servir':
      await Servidor().run();
    case 'entrar':
      exit(await entrar());
    case 'sair':
      exit(await sair());
    case 'status' || null:
      exit(await status());
    case 'tela': // PASTA_DAS_PÁGINAS SOQUETE
      await Tela(Directory(args[1]), args[2], () => _read('tela.json')).start(8788);
    case 'senha-tela':
      _write('tela.json', newPassword(stdin.readLineSync(encoding: utf8)!));
    case 'medir':
      exit(await medir());
    case 'versao':
      stdout.writeln(version);
    default:
      stdout.writeln('Meu Streaming, servidor $version\n\n'
          '  meu-streaming status   mostra se está tudo funcionando\n'
          '  meu-streaming entrar   entra com a conta de dono\n'
          '  meu-streaming sair     tira do acervo os filmes deste computador e sai da conta\n'
          '  meu-streaming atualizar, reiniciar ou desligar');
      exit(args.first == 'ajuda' ? 0 : 2);
  }
}

// ───────────── Arquivos do servidor ─────────────

Map<String, dynamic> _read(String name) {
  try {
    return jsonDecode(File(p.join(_dir.path, name)).readAsStringSync()) as Map<String, dynamic>;
  } catch (_) {
    return {};
  }
}

/// Grava em um arquivo novo que depois troca de nome, para uma queda de
/// energia não deixar um arquivo pela metade.
void _write(String name, Map<String, dynamic> data) {
  final f = File(p.join(_dir.path, name)), tmp = File('${f.path}.$pid.tmp');
  tmp.createSync();
  Process.runSync('chmod', ['600', tmp.path]); // guarda o acesso à conta
  tmp.writeAsStringSync(jsonEncode(data), flush: true);
  tmp.renameSync(f.path);
}

/// Uma pasta por linha; linhas com # são comentários.
List<String> folders() => [
      for (final l in _conf.readAsLinesSync())
        if (l.trim().isNotEmpty && !l.trim().startsWith('#')) p.normalize(l.trim())
    ];

// ───────────── Comandos ─────────────

Future<int> entrar() async {
  final client = http.Client();
  final auth = FirebaseAuthApi(_config, client);
  stdout.write('E-mail da conta de dono: ');
  final email = stdin.readLineSync(encoding: utf8)?.trim() ?? '';
  stdout.write('Senha (não aparece enquanto você digita): ');
  final tty = stdin.hasTerminal;
  if (tty) stdin.echoMode = false;
  final String password;
  try {
    password = stdin.readLineSync(encoding: utf8) ?? '';
  } finally {
    if (tty) stdin.echoMode = true;
    stdout.writeln();
  }
  try {
    await auth.signIn(email, password);
    if (!await auth.emailVerified()) {
      stdout.writeln('Confirme antes o e-mail desta conta, pelo link que você recebeu.');
      return 1;
    }
    await Firestore(_config, auth, client).get('admin/ping');
  } on ApiException catch (e) {
    stdout.writeln(e.denied
        ? 'Esta conta não é a do dono do acervo. Só ele pode ligar um servidor.'
        : e.code.startsWith('TOO_MANY')
            ? 'Muitas tentativas. Espere alguns minutos e tente de novo.'
            : e.status == 400
                ? 'E-mail ou senha errados. Se você só entra com o Google, crie uma senha no app, em "Esqueci a senha".'
                : 'O login respondeu com erro: ${e.code}');
    return 1;
  } on Exception {
    stdout.writeln('Sem internet. Confira a conexão e tente de novo.');
    return 1;
  }
  final s = auth.session!, old = _read('conta.json');
  _write('conta.json', {
    'uid': s.uid,
    'email': s.email,
    'refreshToken': s.refreshToken,
    'serverId': old['serverId'] ?? randomToken(6).replaceAll(RegExp('[-_]'), 'a'),
    'serverToken': old['serverToken'] ?? randomToken(),
  });
  stdout.writeln('Pronto, o servidor entrou como ${s.email}.');
  return 0;
}

/// O serviço precisa estar parado; o comando instalado cuida disso.
Future<int> sair() async {
  final account = _read('conta.json');
  if (account['refreshToken'] == null) {
    stdout.writeln('Este servidor não está em nenhuma conta.');
    return 0;
  }
  final s = Servidor();
  try {
    await s.connect(account);
    await s.refreshCatalog();
    final r = await CatalogSync(s.db!, Tmdb('', s.client)).run(s.scope, const [], s.catalog, const {});
    if (r.failed > 0) {
      stdout.writeln('Alguns títulos não saíram do acervo. Rode o comando de novo.');
      return 1;
    }
    await s.db!.delete('servers/${account['serverId']}');
  } on Exception catch (e) {
    stdout.writeln('Não consegui tirar os filmes do acervo: ${explain(e)}');
    return 1;
  }
  _write('conta.json', {'serverId': account['serverId'], 'serverToken': account['serverToken']});
  for (final n in ['catalogo.json', 'status.json']) {
    final f = File(p.join(_dir.path, n));
    if (f.existsSync()) f.deleteSync();
  }
  stdout.writeln('Os filmes deste computador saíram do acervo. Os arquivos continuam no disco.');
  return 0;
}

Future<int> status() async {
  final account = _read('conta.json'), s = _read('status.json');
  final seen = DateTime.fromMillisecondsSinceEpoch(s['seen'] as int? ?? 0);
  final alive = DateTime.now().difference(seen) < _tick * 3;
  final urls = [for (final u in s['urls'] as List? ?? const []) '$u'];
  final away = [_awayUrl(), ...urls.where(isTailscale)].nonNulls.toList();
  stdout.writeln('Meu Streaming, servidor $version');
  stdout.writeln('Serviço:       ${alive ? 'ligado' : 'parado (veja com: ${_env['MS_LOG'] == null ? 'journalctl -u meu-streaming -n 30' : 'tail ${_env['MS_LOG']}'})'}');
  stdout.writeln('Conta:         ${account['refreshToken'] == null ? 'falta entrar, com: meu-streaming entrar' : account['email']}');
  var home = urls.where((u) => u.startsWith('http://') && !isTailscale(u)).firstOrNull;
  if (home == null) {
    // O serviço ainda não anunciou o endereço, mas a rede pode estar funcionando.
    final ip = (await LocalServer.addresses()).where((ip) => !isTailscale('http://$ip')).firstOrNull;
    home = ip == null ? 'sem rede' : '$ip (a rede funciona, falta o servidor ligar)';
  }
  stdout.writeln('Em casa:       $home');
  stdout.writeln('Fora de casa:  ${away.firstOrNull ?? 'desligado. Para ligar: meu-streaming fora'}');
  stdout.writeln('No acervo:     ${s['titles'] == 1 ? '1 título' : '${s['titles'] ?? 0} títulos'} deste computador');
  stdout.writeln('Situação:      ${s['note'] ?? 'ainda sem informação'}');
  for (final f in folders()) {
    final df = await Process.run('df', ['-h', '--output=avail', f]);
    final free = df.exitCode == 0 ? '${'${df.stdout}'.trim().split('\n').last.trim()} livres' : 'pasta não encontrada';
    stdout.writeln('Pasta:         $f ($free)');
  }
  return alive && s['ok'] == true ? 0 : 1;
}

/// Endereço público do Tailscale Funnel, escrito por quem cuida do Tailscale.
String? _awayUrl() {
  try {
    final u = File(_env['MS_FORA'] ?? p.join(_dir.path, 'fora.txt')).readAsStringSync().trim();
    return u.startsWith('https://') ? u : null;
  } on FileSystemException {
    return null;
  }
}

/// Baixa um vídeo deste computador pelo endereço público, para saber quantas
/// pessoas o caminho aguenta.
Future<int> medir() async {
  final base = _awayUrl(), token = _read('conta.json')['serverToken'] as String?;
  if (base == null || token == null) {
    stdout.writeln('Ligue antes o acesso de fora de casa, com: meu-streaming fora');
    return 1;
  }
  final server = LocalServer(), roots = {for (final f in folders()) LocalServer.rootCode(f): f};
  final films = [
    for (final f in await LocalServer.scan(roots))
      if (videoExts.contains(f.id.split('.').last.toLowerCase())) f
  ]..sort((a, b) => b.size.compareTo(a.size));
  if (films.isEmpty) {
    stdout.writeln('Coloque um filme na pasta antes de medir.');
    return 1;
  }
  stdout.writeln('Medindo por 20 segundos, como se 6 pessoas estivessem assistindo.');
  final uri = Uri.parse(server.fileUrl(base, films.first.id, token, films.first.path));
  final clock = Stopwatch()..start();
  var bytes = 0;
  const limit = Duration(seconds: 20);
  Future<void> watch(HttpClient http) async {
    while (clock.elapsed < limit) {
      final r = await (await http.getUrl(uri)).close();
      if (r.statusCode != 200) throw HttpException('resposta ${r.statusCode}');
      await for (final part in r) {
        bytes += part.length;
        if (clock.elapsed >= limit) return;
      }
    }
  }

  final clients = [for (var i = 0; i < 6; i++) HttpClient()..connectionTimeout = const Duration(seconds: 15)];
  // Uma conexão que cai não derruba a medida das outras.
  Object? error;
  final all = Future.wait([for (final c in clients) watch(c).catchError((Object e) => error = e)]);
  await all.timeout(limit + const Duration(seconds: 5), onTimeout: () => const []);
  for (final c in clients) {
    c.close(force: true);
  }
  if (bytes == 0) {
    stdout.writeln('Não consegui abrir $base. O endereço novo pode levar uns 10 minutos para funcionar.${error == null ? '' : ' ($error)'}');
    return 1;
  }
  final mbps = bytes * 8 / 1e6 / (clock.elapsedMilliseconds / 1000);
  stdout.writeln('Velocidade de fora de casa: ${mbps.toStringAsFixed(1)} Mbps no total, ou ${(mbps / 6).toStringAsFixed(1)} Mbps para cada uma de 6 telas.');
  stdout.writeln('Um filme de 2 horas com 4 GB usa uns 5 Mbps.');
  return 0;
}

/// O Tailscale usa a faixa 100.64.0.0/10.
bool isTailscale(String url) {
  final ip = Uri.parse(url).host.split('.');
  final second = int.tryParse(ip.elementAtOrNull(1) ?? '') ?? 0;
  return ip.first == '100' && second >= 64 && second < 128;
}

String explain(Object e) => switch (e) {
      ApiException(status: 400 || 401) => 'o login venceu. Entre de novo com: meu-streaming entrar',
      ApiException(denied: true) => 'esta conta não é a do dono do acervo',
      ApiException(:final code) => 'o acervo respondeu com erro ($code)',
      FileSystemException(:final message, :final path) => '$message: $path',
      _ => 'sem internet',
    };

// ───────────── Serviço ─────────────

class Servidor {
  final client = http.Client();
  final server = LocalServer();
  FirebaseAuthApi? _auth;
  Firestore? db;
  String scope = '';
  Map<String, Title> catalog = {};
  String? _cursor;
  String _login = '', _announced = '', _synced = '', _note = '', _done = '';
  DateTime _announceAt = DateTime(2000), _syncAt = DateTime(2000);
  List<String> _urls = [];

  Future<void> run() async {
    stdout.writeln('Meu Streaming, servidor $version');
    while (true) {
      var wait = _tick;
      try {
        final account = _read('conta.json');
        if (account['refreshToken'] == null) {
          _status('Falta entrar com a conta de dono.', ok: false);
          wait = const Duration(seconds: 5);
        } else {
          await _cycle(account);
        }
      } catch (e) {
        _status('Tentando de novo: ${explain(e)}', ok: false);
      }
      await Future.delayed(wait);
    }
  }

  void _status(String note, {bool ok = true}) {
    if (note != _note) stdout.writeln(_note = note);
    try {
      _write('status.json', {
        'seen': DateTime.now().millisecondsSinceEpoch,
        'ok': ok,
        'note': note,
        'urls': _urls,
        'titles': catalog.values.where((t) => !t.deleted && t.allFiles.any((f) => f.scope == scope)).length,
      });
    } on FileSystemException catch (e) {
      stderr.writeln('Não consegui gravar em ${_dir.path}: ${e.osError?.message}'); // disco cheio: continua servindo
    }
  }

  Future<void> connect(Map<String, dynamic> account) async {
    scope = 'hd:${account['serverId']}';
    if (_login == account['refreshToken']) return;
    _auth = FirebaseAuthApi(_config, client);
    await _auth!.restore(account['uid'] as String, account['email'] as String, account['refreshToken'] as String);
    db = Firestore(_config, _auth!, client);
    final m = _read('catalogo.json');
    if (m['project'] == _config.projectId) {
      _cursor = m['cursor'] as String?;
      catalog = {
        for (final e in (m['titles'] as Map).entries) e.key as String: Title.fromMap(e.key as String, e.value as Map)
      };
    }
    _login = account['refreshToken'] as String;
    _announced = _synced = '';
  }

  Future<void> _cycle(Map<String, dynamic> account) async {
    await connect(account);
    server.roots = {for (final f in folders()) LocalServer.rootCode(f): f};
    server.token = account['serverToken'] as String;
    final oldUntil = DateTime.fromMillisecondsSinceEpoch(account['oldUntil'] as int? ?? 0);
    server.oldToken = DateTime.now().isBefore(oldUntil) ? account['oldToken'] as String : '';
    await server.start(); // antes da internet, para a casa continuar assistindo sem ela
    if (_port != null && server.port != _port) {
      // O firewall só abre esta porta. Em outra, o app não alcançaria os vídeos.
      await server.stop();
      return _status('A porta $_port está ocupada por outro programa. Reinicie o notebook.', ok: false);
    }

    final now = DateTime.now();
    _urls = [for (final ip in await LocalServer.addresses()) 'http://$ip:${server.port}', ?_awayUrl()];
    if (_urls.join() != _announced || now.difference(_announceAt) > const Duration(minutes: 5)) {
      await _checkMembers(account);
      await db!.set('servers/${account['serverId']}', {
        'name': Platform.localHostname,
        'urls': _urls,
        'token': server.token,
        'seen': now.millisecondsSinceEpoch,
      });
      _announced = _urls.join();
      _announceAt = now;
    }

    // Ler o disco é barato; o acervo só é consultado se algo mudou nele, ou a
    // cada 10 minutos, para aplicar identificações corrigidas no app.
    final files = _settled(await LocalServer.scan(server.roots));
    final sign = ([for (final f in files) '${f.id}:${f.size}']..sort()).join('\n');
    if (sign == _synced && now.isBefore(_syncAt)) return _status(_done);
    await _sync(files, sign);
  }

  /// Quem saiu da lista de contas ainda conhece o código dos vídeos, e com o
  /// endereço público poderia continuar assistindo. Por isso o código muda. O
  /// anterior vale por mais 6 horas, para não cortar um filme no meio.
  Future<void> _checkMembers(Map<String, dynamic> account) async {
    final now = [for (final d in await db!.list('members')) d.id]..sort();
    final before = [for (final m in _read('contas.json')['contas'] as List? ?? const []) '$m'];
    if (before.any((m) => !now.contains(m))) {
      account
        ..['oldToken'] = account['serverToken']
        ..['oldUntil'] = DateTime.now().add(const Duration(hours: 6)).millisecondsSinceEpoch
        ..['serverToken'] = randomToken();
      _write('conta.json', account);
      server.oldToken = server.token;
      server.token = account['serverToken'] as String;
      stdout.writeln('Uma conta saiu do acervo. Troquei o código dos vídeos.');
    }
    if (before.join() != now.join()) _write('contas.json', {'contas': now});
  }

  /// Deixa para depois os arquivos que ainda estão sendo copiados.
  List<ScannedFile> _settled(List<ScannedFile> files) {
    final known = {for (final t in catalog.values) for (final f in t.allFiles) if (f.scope == scope) f.id};
    bool copying(ScannedFile f) {
      if (known.contains(f.id)) return false;
      final path = server.resolve(f.id);
      return path != null && DateTime.now().difference(path.lastModifiedSync()).abs() < _tick;
    }

    return [for (final f in files) if (!copying(f)) f];
  }

  Future<void> _sync(List<ScannedFile> files, String sign) async {
    await refreshCatalog();
    final had = {for (final t in catalog.values) for (final f in t.allFiles) if (f.scope == scope) f.id.split('/').first};
    for (final r in server.roots.entries) {
      final empty = !files.any((f) => f.id.startsWith('${r.key}/') && videoExts.contains(f.id.split('.').last.toLowerCase()));
      if (empty && had.contains(r.key)) {
        // Um HD externo desligado deixa a pasta vazia no lugar dele.
        return _status('A pasta ${r.value} ficou vazia, então mantive o acervo. Se você apagou tudo, rode: meu-streaming sair', ok: false);
      }
    }
    final key = (await db!.get('secrets/app'))?.data['tmdb'] as String? ?? '';
    if (key.isEmpty) return _status('Falta a chave do TMDB. Coloque no app, em Acervo.', ok: false);
    final overrides = {for (final d in await db!.list('overrides')) d.data['key'] as String: d.data['imdb'] as String};
    final result =
        await CatalogSync(db!, Tmdb(key, client), onStatus: _status, probe: _probe).run(scope, files, catalog, overrides);
    _saveCatalog();
    _synced = sign;
    _syncAt = DateTime.now().add(Duration(minutes: result.failed > 0 ? 2 : 10));
    final t = DateTime.now();
    if (result.added + result.updated + result.removed + result.failed > 0) stdout.writeln('Acervo: $result');
    _status(_done = 'Tudo certo. Última busca às ${'${t.hour}'.padLeft(2, '0')}:${'${t.minute}'.padLeft(2, '0')}: $result.');
  }

  Future<int> _probe(String id) async {
    final f = server.resolve(id);
    return f == null ? 0 : probeQuality(f);
  }

  Future<void> refreshCatalog() async {
    var since = _cursor;
    if (since != null) since = DateTime.parse(since).subtract(const Duration(minutes: 2)).toUtc().toIso8601String();
    for (final d in await db!.changedSince('titles', since)) {
      catalog[d.id] = Title.fromMap(d.id, d.data, updateTime: d.updateTime);
      _cursor = d.data['at'] as String;
    }
    _saveCatalog();
  }

  void _saveCatalog() => _write('catalogo.json', {
        'project': _config.projectId,
        'cursor': _cursor,
        'titles': {for (final t in catalog.values) t.id: {...t.toMap(), '_ut': t.updateTime}},
      });
}
