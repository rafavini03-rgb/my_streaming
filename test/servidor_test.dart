// O servidor para Linux (servidor/) junto com o app. Usa os mesmos serviços de
// mentira de integration_test.dart e o programa compilado em MS_SERVIDOR.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:meu_streaming/core/app.dart';
import 'package:meu_streaming/core/config.dart';
import 'package:meu_streaming/core/firebase.dart';
import 'package:shared_preferences/shared_preferences.dart';

final env = Platform.environment;
const cfg = AppConfig('demo-meu', 'fake-key');
final web = http.Client();

Future<void> verify(String email) async {
  final r = await web.get(Uri.parse('http://127.0.0.1:9099/emulator/v1/projects/demo-meu/oobCodes'));
  final c = (jsonDecode(r.body)['oobCodes'] as List).lastWhere((x) => x['email'] == email && x['requestType'] == 'VERIFY_EMAIL');
  await web.get(Uri.parse('${c['oobLink']}'.replaceFirst('0.0.0.0', '127.0.0.1')));
}

Future<App> account(String email) async {
  SharedPreferences.setMockInitialValues({});
  final a = App()
    ..prefs = await SharedPreferences.getInstance()
    ..dir = Directory.systemTemp.createTempSync('ms_app');
  await a.downloads.open(Directory('${a.dir.path}/downloads'));
  await a.saveConfig(cfg);
  await a.login(email, 'segredo1', create: true);
  await verify(email);
  return a;
}

void main() {
  final on = env['MS_SERVIDOR'] != null;
  late App dono, amigo;
  late Directory dir, films;
  Process? service;

  Map<String, String> vars() =>
      {'MS_DATA': dir.path, 'MS_CONF': '${dir.path}/pastas.conf', 'MS_TICK': '1', 'MS_CONFIG': cfg.toCode()};
  Future<(int, String)> run(String cmd, [String input = '']) async {
    final p = await Process.start(env['MS_SERVIDOR']!, [cmd], environment: vars());
    p.stdin.write(input);
    await p.stdin.close();
    final out = await utf8.decodeStream(p.stdout);
    return (await p.exitCode, out);
  }

  Future<void> start() async {
    service = await Process.start(env['MS_SERVIDOR']!, ['servir'], environment: vars());
    service!.stdout.drain<void>();
    service!.stderr.transform(utf8.decoder).listen(stderr.write);
  }

  void film(String path) {
    final f = File('${films.path}/$path')..parent.createSync(recursive: true);
    File('${env['MS_LAB']}/media/a.mp4').copySync(f.path);
  }

  Future<void> until(bool Function() ok) async {
    for (var i = 0; i < 40 && !ok(); i++) {
      await Future.delayed(const Duration(milliseconds: 500));
      await amigo.refreshCatalog();
    }
    expect(ok(), isTrue, reason: (await run('status')).$2);
  }

  bool has(String id) => amigo.catalog[id]?.deleted == false;

  setUpAll(() async {
    if (!on) return;
    await web.delete(Uri.parse('http://127.0.0.1:8080/emulator/v1/projects/demo-meu/databases/(default)/documents'));
    await web.delete(Uri.parse('http://127.0.0.1:9099/emulator/v1/projects/demo-meu/accounts'));
    dir = Directory.systemTemp.createTempSync('ms_servidor');
    films = Directory('${dir.path}/filmes')..createSync();
    File('${dir.path}/pastas.conf').writeAsStringSync('# comentário\n${films.path}/\n');
    dono = await account('dono@teste.com');
    await dono.enter();
    await dono.addMember('amigo@teste.com');
    amigo = await account('amigo@teste.com');
    await amigo.enter();
    await dono.saveLibrary(tmdb: 'chavetmdb', sa: '', drive: []);
  });
  tearDownAll(() => service?.kill());

  test('só a conta de dono liga o servidor', () async {
    expect((await run('entrar', 'dono@teste.com\nerrada\n')).$2, contains('senha errados'));
    expect((await run('entrar', 'amigo@teste.com\nsegredo1\n')).$2, contains('não é a do dono'));
    expect(File('${dir.path}/conta.json').existsSync(), isFalse);
  }, skip: !on);

  test('espera o login, cataloga e transmite para outra conta', () async {
    film('Filmes/Cidade de Vidro (2021).mp4');
    film('Séries/Farol/Temporada 1/01.mp4');
    File('${films.path}/senha.txt').writeAsStringSync('segredo');
    await start();
    await Future.delayed(const Duration(seconds: 1));
    expect((await run('status')).$2, contains('falta entrar'));
    expect((await run('entrar', 'dono@teste.com\nsegredo1\n')).$1, 0);
    expect(File('${dir.path}/conta.json').statSync().modeString(), 'rw-------');
    await until(() => has('m1') && has('t50'));
    final v = await amigo.resolve(amigo.catalog['m1']!.files.single);
    final r = await web.get(Uri.parse(v.url), headers: {'range': 'bytes=-500'});
    expect([r.statusCode, r.bodyBytes.length], [206, 500]);
    final (code, text) = await run('status');
    expect([code, text], [0, allOf(contains('2 títulos'), contains('Tudo certo'))]);
  }, skip: !on);

  test('filme novo e filme apagado', () async {
    film('Filmes/O Último Trem (2010).mp4');
    await until(() => has('m3'));
    File('${films.path}/Filmes/O Último Trem (2010).mp4').deleteSync();
    await until(() => !has('m3'));
    expect(has('m1'), isTrue);
  }, skip: !on);

  test('biblioteca Meu Streaming: pastas, idade, coleção, 4K e episódio duplo', () async {
    const r = 'Meu Streaming';
    film('$r/Filmes/Velozes & Furiosos!/Velozes e Furiosos (2001) 1080p IMAX {14}.mp4');
    film('$r/Filmes/Velozes & Furiosos!/Mar Aberto (2015) 720p {L}.mp4');
    film('$r/4K/Filmes/Velozes e Furiosos (2001) 2160p {14}.mp4');
    film('$r/Séries/Rota 9 {12}/Temporada 1/Rota 9 S01E01-E02 720p.mp4');
    film('$r/Séries/Rota 9 {12}/Temporada 1/Rota 9 S01E03 720p.mp4.parcial');
    Directory('${films.path}/$r/Shows').createSync();
    await until(() => has('m10') && has('m6') && has('t51'));
    final v = amigo.catalog['m10']!, s = amigo.catalog['t51']!;
    expect([v.files.length, v.age, v.sagaId], [2, '14', 0]);
    expect([for (final f in v.files) f.edition], containsAll(['', 'IMAX']));
    expect([amigo.sagas.single.name, amigo.sagas.single.films.length], ['Velozes & Furiosos!', 2]);
    expect([s.age, s.episodes.single.number, s.episodes.single.title], ['12', '1-2', 'Maré baixa / O que ficou']);
    expect(amigo.catalog['m1']!.age, '16', reason: 'sem idade no nome, vale a do TMDB');
    expect(amigo.catalog['t50']!.age, '16');
    final url = (await amigo.resolve(v.files.first)).url;
    expect((await web.get(Uri.parse(url), headers: {'range': 'bytes=0-9'})).bodyBytes.length, 10);
    Directory('${films.path}/$r').deleteSync(recursive: true);
    await until(() => !has('m10') && !has('t51'));
  }, skip: !on);

  test('pasta vazia ou ausente não esvazia o acervo', () async {
    final away = films.renameSync('${dir.path}/fora');
    await Future.delayed(const Duration(seconds: 3));
    expect((await run('status')).$2, contains('Pasta não encontrada'));
    films.createSync();
    await Future.delayed(const Duration(seconds: 3));
    expect((await run('status')).$2, contains('ficou vazia'));
    await amigo.refreshCatalog();
    expect([has('m1'), has('t50')], [true, true]);
    films.deleteSync();
    away.renameSync(films.path);
    await Future.delayed(const Duration(seconds: 3));
    expect((await run('status')).$1, 0);
  }, skip: !on);

  test('religar usa a mesma conta e o mesmo endereço', () async {
    final before = amigo.servers.keys.toSet();
    service!.kill();
    await service!.exitCode;
    await expectLater(amigo.resolve(amigo.catalog['m1']!.files.single), throwsA(isA<ApiException>()));
    await start();
    await Future.delayed(const Duration(seconds: 3));
    expect((await amigo.resolve(amigo.catalog['m1']!.files.single)).url, contains('/f/'));
    expect(amigo.servers.keys.toSet(), before);
    expect((await run('status')).$1, 0);
  }, skip: !on);

  test('endereço público é anunciado, e o código muda quando uma conta sai', () async {
    Future<Map<String, dynamic>> info() async => (await dono.db!.list('servers')).single.data;
    await dono.addMember('saiu@teste.com');
    final file = File('${dir.path}/fora.txt')..writeAsStringSync('https://note.exemplo.ts.net\n');
    await Future.delayed(const Duration(seconds: 4));
    final before = await info();
    expect(before['urls'], contains('https://note.exemplo.ts.net'));
    expect((await run('status')).$2, contains('Fora de casa:  https://note.exemplo.ts.net'));

    await dono.removeMember('saiu@teste.com');
    file.deleteSync();
    await Future.delayed(const Duration(seconds: 4));
    final after = await info();
    expect(after['urls'], isNot(contains('https://note.exemplo.ts.net')));
    expect(after['token'], isNot(before['token']));
    final file1 = amigo.catalog['m1']!.files.single;
    final old = (await amigo.resolve(file1)).url;
    Future<int> get(Object? token) async =>
        (await web.head(Uri.parse(old.replaceFirst(RegExp(r'(?<=/f/[^/]+/)[^/]+'), '$token')))).statusCode;
    expect([await get(after['token']), await get(before['token']), await get('errado')], [200, 200, 403]);
  }, skip: !on);

  test('sair tira só os filmes deste computador', () async {
    service!.kill();
    await service!.exitCode;
    expect((await run('sair')).$1, 0);
    await amigo.refreshCatalog();
    expect([has('m1'), has('t50')], [false, false]);
    expect(await dono.db!.list('servers'), isEmpty);
    expect(File('${films.path}/Filmes/Cidade de Vidro (2021).mp4').existsSync(), isTrue);
  }, skip: !on);
}
