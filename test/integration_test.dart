// Testes contra serviços de mentira (tool/lab). Sem eles no ar, são pulados.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:meu_streaming/cast/cast.dart';
import 'package:meu_streaming/cast/chromecast.dart';
import 'package:meu_streaming/cast/discovery.dart';
import 'package:meu_streaming/cast/dlna.dart';
import 'package:meu_streaming/core/app.dart';
import 'package:meu_streaming/core/config.dart';
import 'package:meu_streaming/core/downloads.dart';
import 'package:meu_streaming/core/firebase.dart';
import 'package:meu_streaming/core/local_server.dart';
import 'package:meu_streaming/core/models.dart';
import 'package:shared_preferences/shared_preferences.dart';

final env = Platform.environment;
const cfg = AppConfig('demo-meu', 'fake-key');
final web = http.Client();

Future<Map> ctl(Map m) async =>
    jsonDecode((await web.post(Uri.parse('http://127.0.0.1:9500/ctl'), body: jsonEncode(m))).body) as Map;

Future<void> verify(String email) async {
  final r = await web.get(Uri.parse('http://127.0.0.1:9099/emulator/v1/projects/demo-meu/oobCodes'));
  final c = (jsonDecode(r.body)['oobCodes'] as List).lastWhere((x) => x['email'] == email && x['requestType'] == 'VERIFY_EMAIL');
  await web.get(Uri.parse('${c['oobLink']}'.replaceFirst('0.0.0.0', '127.0.0.1')));
}

Future<App> open(String name) async {
  SharedPreferences.setMockInitialValues({});
  final a = App()
    ..prefs = await SharedPreferences.getInstance()
    ..dir = Directory.systemTemp.createTempSync('ms_$name');
  await a.downloads.open(Directory('${a.dir.path}/downloads'));
  await a.saveConfig(cfg);
  return a;
}

Future<void> until(bool Function() ok, [int seconds = 20]) async {
  for (var i = 0; i < seconds * 10 && !ok(); i++) {
    await Future.delayed(const Duration(milliseconds: 100));
  }
  expect(ok(), isTrue);
}

void main() {
  final on = env['MS_FIRESTORE'] != null;
  late App dono, ana;
  final sa = jsonEncode({
    'type': 'service_account', 'client_email': 'robo@demo.iam.gserviceaccount.com', 'client_id': '1', 'private_key_id': '1',
    'private_key': on ? File('${env['MS_LAB']}/sa.pem').readAsStringSync() : '',
  });

  setUpAll(() async {
    if (!on) return;
    await web.delete(Uri.parse('http://127.0.0.1:8080/emulator/v1/projects/demo-meu/databases/(default)/documents'));
    await web.delete(Uri.parse('http://127.0.0.1:9099/emulator/v1/projects/demo-meu/accounts'));
    dono = await open('dono');
    ana = await open('ana');
  });

  test('contas: confirmação de e-mail e liberação pelo dono', () async {
    await dono.login('dono@teste.com', 'segredo1', create: true);
    expect(dono.stage, Stage.verify);
    await verify('dono@teste.com');
    await dono.enter();
    expect([dono.stage, dono.admin], [Stage.profiles, true]);

    await ana.login('Ana@teste.com', 'segredo1', create: true);
    expect(ana.stage, Stage.verify);
    await dono.addMember('ana@teste.com');
    await ana.enter();
    expect(ana.stage, Stage.verify, reason: 'liberada, mas sem confirmar o e-mail');
    await dono.removeMember('ana@teste.com');
    await verify('ana@teste.com');
    await ana.enter();
    expect(ana.stage, Stage.waiting, reason: 'confirmada, mas não liberada');
    await dono.addMember('ana@teste.com');
    await ana.enter();
    expect([ana.stage, ana.admin], [Stage.profiles, false]);
  }, skip: !on);

  test('catálogo: Drive, capas, séries e catálogos por pasta', () async {
    await expectLater(dono.saveLibrary(tmdb: 'chavetmdb', sa: sa, drive: [{'id': 'NAOEXISTE123', 'name': ''}]),
        throwsA(isA<ApiException>().having((e) => e.code, 'aviso', contains('robo@demo'))));
    await dono.saveLibrary(tmdb: 'chavetmdb', sa: sa, drive: [{'id': 'ROOTFOLDER01', 'name': ''}]);
    await until(() => !dono.syncing);
    final t = {for (final x in dono.titles) x.id: x};
    expect(dono.lastSync, contains('11 novos'));
    expect([t['m2']!.name, t['m2']!.imdbId, t['m2']!.poster], ['Além da Órbita', 'tt0000002', '/p2.jpg']);
    expect(t['t50']!.seasons, [1, 2]);
    expect(t['t50']!.episodes.length, 8);
    expect(t['t50']!.episodes.first.name, 'Maré baixa');
    expect(t['m1']!.files.single.subs.single.lang, 'pt-br');
    expect(t['m4']!.cats, ['Infantil']);
    expect(t.values.where((x) => !x.identified).single.name, 'Vídeo da praia');
  }, skip: !on);

  test('sagas: filmes da mesma coleção, na ordem de lançamento, também no catálogo antigo', () async {
    final s = dono.sagas.single;
    expect([s.name, [for (final t in s.films) t.name]], ['Linha de Fogo', ['O Último Trem', 'Código Sombra']]);
    // Título gravado antes desta versão: a saga é buscada na próxima atualização.
    final old = dono.catalog['m3']!.toMap()..removeWhere((k, _) => const {'sg', 'sgn', 'sgp', 'date'}.contains(k));
    await dono.db!.set('titles/m3', {...old, 'at': const ServerTime()});
    await dono.syncLibrary();
    expect(dono.sagas.single.films.length, 2);
    expect(dono.catalog['m1']!.sagaId, 0);
  }, skip: !on);

  test('sem mudança, nada é gravado nem consultado de novo', () async {
    await ctl({'clear': true});
    await dono.syncLibrary();
    expect(dono.lastSync, contains('nada mudou'));
    expect((await ctl({}))['log'], lessThan(8));
  }, skip: !on);

  test('outra conta recebe sozinha filme novo, episódio novo e remoção', () async {
    await ana.refreshCatalog();
    expect(ana.titles.length, 11);
    await ctl({'add': [['novo', 'Farol S02E05.mp4', 'dF2', 'a.mp4'], ['of', 'Oficina.S01E01.mkv', 'dSERIES', 'a.mkv']], 'rm': ['mv3']});
    await dono.syncLibrary();
    expect(dono.lastSync, contains('1 novos, 1 atualizados, 1 removidos'));
    await ana.refreshCatalog();
    expect(ana.catalog['t50']!.episodes.last.key, 's2e5');
    expect(ana.catalog['t52']!.name, 'Oficina');
    expect(ana.titles.any((x) => x.id == 'm5'), isFalse);
    expect(ana.titles.first.id, anyOf('t50', 't52'));
  }, skip: !on);

  test('pasta sem acesso não esvazia o catálogo', () async {
    await ctl({'rm': ['ROOTFOLDER01']});
    await dono.syncLibrary();
    expect(dono.lastSync, contains('não está compartilhada'));
    expect(dono.titles.length, 11);
    await ctl({'add': [['ROOTFOLDER01', 'Acervo', 'x']]});
  }, skip: !on);

  test('versões do mesmo filme: um título só, com a resolução de cada arquivo', () async {
    await ctl({'add': [
      ['uhd1', 'Premonição 6.mkv', 'dFILMES', 'a.mkv'], ['pre2', 'Premonição 6 IMAX 1080p Dublado.mp4', 'dFILMES', 'a.mp4'],
      ['vf1', 'Velozes e Furiosos 1 (IMAX).mkv', 'dFILMES', 'a.mkv'], ['vf2', 'Velozes.e.Furiosos.2001.720p.mp4', 'dFILMES', 'a.mp4'],
    ]});
    await dono.syncLibrary();
    expect(dono.lastSync, contains('2 novos'));
    final p = dono.catalog['m9']!, v = dono.catalog['m10']!;
    expect({for (final f in p.files) f.version}, {'4K', '1080p · IMAX · Dublado'});
    expect({for (final f in v.files) f.version}, {'IMAX', '720p'});
    await ana.refreshCatalog();
    final t = PlayTarget(ana.catalog['m9']!, null, null);
    expect(ana.versions(t).first.height, 1080, reason: '4K só quando a pessoa pede');
    await ana.chooseVersion(t.title, t.files.firstWhere((f) => f.height == 2160));
    expect([ana.versions(t).first.height, ana.versions(t, tv: true).first.height], [2160, 1080]);
    // Origem fora do ar: abre a outra versão.
    final (f, _) = await ana.openFirst([const FileRef('hd:nenhum', 'x', 'x.mp4', 1), ...ana.versions(t)]);
    expect(f.id, 'uhd1');
    await ctl({'clear': true});
    await dono.syncLibrary();
    expect(dono.lastSync, contains('nada mudou'));
    await ctl({'rm': ['uhd1', 'pre2', 'vf1', 'vf2']});
    await dono.syncLibrary();
    expect(dono.titles.length, 11);
  }, skip: !on);

  test('shows: foto do artista quando não estão no TMDB, e troca manual', () async {
    await ctl({'add': [
      ['dSHOW', 'Shows', 'ROOTFOLDER01'], ['sh1', 'Coldplay - Live in Buenos Aires (2022).mp4', 'dSHOW', 'a.mp4'],
      ['sh2', 'Rock in Rio 2019 - Iron Maiden.mp4', 'dSHOW', 'a.mp4'], ['sh3', 'Banda da Escola Ao Vivo.mp4', 'dSHOW', 'a.mp4'],
    ]});
    await dono.syncLibrary();
    Title show(App a, String id) => a.titles.firstWhere((t) => t.files.any((f) => f.id == id));
    final c = show(dono, 'sh1'), i = show(dono, 'sh2'), b = show(dono, 'sh3');
    expect([c.isShow, c.identified, c.year, c.cast, c.poster, c.backdrop], [true, false, 2022, ['Coldplay'], endsWith('/b1.jpg'), endsWith('/b2.jpg')]);
    expect(c.overview, allOf(startsWith('Coldplay é uma banda'), hasLength(lessThan(601)), endsWith('.')));
    expect([i.name, i.cast, i.poster], ['Rock in Rio 2019 - Iron Maiden', ['Iron Maiden'], endsWith('/b3.jpg')]);
    expect([b.name, b.poster], ['Banda da Escola Ao Vivo', null]);
    expect(dono.unidentified.any((t) => t.isShow), isFalse);
    // A imagem escolhida pelo dono fica, e chega às outras contas.
    final options = await dono.searchShowArt('Iron Maiden');
    await dono.setShowArt(b.id, options.last);
    await dono.syncLibrary();
    expect(dono.lastSync, contains('nada mudou'));
    await ana.refreshCatalog();
    expect(show(ana, 'sh3').poster, options.last.image);
    await expectLater(ana.setShowArt(b.id, options.first), throwsA(isA<ApiException>()));
    await ctl({'rm': ['dSHOW', 'sh1', 'sh2', 'sh3']});
    await dono.syncLibrary();
    expect(dono.titles.length, 11);
  }, skip: !on);

  test('identificação manual: pesquisa por nome, por link do IMDb e escolha', () async {
    final t = dono.titles.firstWhere((x) => !x.identified);
    expect(dono.unidentified.single.id, t.id);
    expect(ana.unidentified, isEmpty);
    expect((await dono.searchTmdb('https://www.imdb.com/title/tt0000005/')).single.id, 'm5');
    expect((await dono.searchTmdb('zzzz')), isEmpty);
    final hit = (await dono.searchTmdb('Night in Recife')).first;
    expect([hit.id, hit.name, hit.year, hit.isSeries], ['m5', 'Noite em Recife', 2022, false]);
    expect((await dono.searchTmdb('Farol')).first.id, 't50');
    expect(await dono.fixTitle(t, hit.id), isTrue);
    expect(dono.titles.any((x) => !x.identified), isFalse);
    expect(dono.catalog['m5']!.files.single.name, 'Vídeo da praia.mp4');
    await dono.syncLibrary();
    expect(dono.lastSync, contains('nada mudou'));
  }, skip: !on);

  test('perfis separados e progresso sincronizado entre aparelhos', () async {
    await ana.saveProfile(null, 'Ana', 0, false);
    await ana.saveProfile(null, 'Bia', 1, true);
    await ana.selectProfile(ana.profiles.firstWhere((x) => x.name == 'Ana'));
    await ana.setFavorite('m1', true);
    await ana.setLike('m2', 1);
    await ana.setProgress('m1', 'm', const Duration(minutes: 30), const Duration(minutes: 130));
    await ana.setProgress('t50', 's1e4', const Duration(minutes: 43), const Duration(minutes: 44));
    await ana.saveList(UserList('l1', 'Fim de semana', ['m1', 't50']));
    expect(ana.target(ana.catalog['t50']!)!.key, 's2e1');
    expect([for (final x in ana.continueWatching) x.id], ['t50', 'm1']);
    expect(ana.recommended, isNotEmpty);

    final tv = await open('ana_pc');
    await tv.login('ana@teste.com', 'segredo1', create: false);
    await until(() => tv.catalog.isNotEmpty);
    await tv.selectProfile(tv.profiles.firstWhere((x) => x.name == 'Ana'));
    expect(tv.stateOf('m1').favorite, isTrue);
    expect(tv.stateOf('m1').progress['m']!.pos, 1800);
    expect(tv.lists['l1']!.items, ['m1', 't50']);
    await tv.setProgress('m1', 'm', const Duration(minutes: 50), const Duration(minutes: 130));
    await ana.refreshAll();
    expect(ana.stateOf('m1').progress['m']!.pos, 3000);
    await tv.selectProfile(tv.profiles.firstWhere((x) => x.name == 'Bia'));
    expect(tv.stateOf('m1').favorite, isFalse);
    expect(tv.titles.every((x) => x.forKids), isTrue);
    await tv.signOut();
  }, skip: !on);

  test('login com Google: mesma conta, só pela página do app', () async {
    Future<Map> google(String email) async => jsonDecode((await web.post(
            Uri.parse('http://127.0.0.1:9099/identitytoolkit.googleapis.com/v1/accounts:signInWithIdp?key=fake-key'),
            headers: {'content-type': 'application/json'},
            body: jsonEncode({
              'requestUri': 'http://localhost', 'returnSecureToken': true,
              'postBody': 'providerId=google.com&id_token=${Uri.encodeComponent(jsonEncode({'sub': email, 'email': email, 'email_verified': true}))}',
            }))).body) as Map;
    final cel = await open('ana_google');
    final m = await google('ana@teste.com');
    var refused = 0;
    expect(await cel.loginWithGoogle((u) async {
      expect(u.host, 'localhost');
      final local = u.replace(host: '127.0.0.1');
      final body = jsonEncode({'uid': m['localId'], 'email': 'Ana@teste.com', 'refreshToken': m['refreshToken']});
      expect((await web.get(local)).body, contains('Continuar com o Google'));
      refused = (await web.post(local, headers: {'origin': 'http://site.com'}, body: body)).statusCode;
      expect((await web.get(local.replace(path: '/entrar/outro'))).statusCode, 404);
      await web.post(local, headers: {'origin': 'http://localhost:${u.port}'}, body: body);
      return true;
    }), isTrue);
    expect([refused, cel.uid, cel.stage, cel.admin], [410, ana.uid, Stage.profiles, false]);
    expect(cel.profiles.length, 2);

    // Desistir volta para o login, e conta não liberada continua de fora.
    final outro = await open('outro_google');
    final wait = outro.loginWithGoogle((_) async => true);
    outro.googleLogin!.cancel();
    expect([await wait, outro.stage, outro.googleLogin], [false, Stage.login, null]);
    final n = await google('novo@teste.com');
    await outro.loginWithGoogle((u) async {
      await web.post(u.replace(host: '127.0.0.1'), headers: {'origin': 'http://localhost:${u.port}'},
          body: jsonEncode({'uid': n['localId'], 'email': n['email'], 'refreshToken': n['refreshToken']}));
      return true;
    });
    expect(outro.stage, Stage.waiting);
  }, skip: !on);

  test('sugestões e regras de acesso', () async {
    await ana.sendSuggestion('Coloca Rota 9, temporada 2');
    final s = await dono.suggestions();
    expect([s.single.email, s.single.profile], ['ana@teste.com', 'Ana']);
    await dono.answerSuggestion(s.single.id, 'adicionada');
    expect((await ana.suggestions()).single.status, 'adicionada');
    final denied = throwsA(isA<ApiException>().having((e) => e.status, 'status', 403));
    await expectLater(ana.db!.list('suggestions'), denied);
    await expectLater(ana.db!.set('titles/x', {'name': 'x'}), denied);
    await expectLater(ana.addMember('eu@x.com'), denied);
    await expectLater(ana.db!.list('users/${dono.uid}/profiles'), denied);
    await expectLater(ana.answerSuggestion(s.single.id, 'nova'), denied);
    final intruso = await open('intruso');
    await intruso.login('x@teste.com', 'segredo1', create: true);
    await expectLater(intruso.db!.get('secrets/app'), denied);
    await expectLater(intruso.db!.list('titles'), denied);
  }, skip: !on);

  test('vídeo do Drive: partes, acesso vencido e conexão que cai', () async {
    final data = File('${env['MS_LAB']}/media/a.mp4').readAsBytesSync();
    final v = await ana.resolve(ana.catalog['m1']!.files.first);
    final r = await web.get(Uri.parse(v.url), headers: {'range': 'bytes=5000-5999'});
    expect([r.statusCode, r.headers['content-range']], [206, 'bytes 5000-5999/${data.length}']);
    expect(r.bodyBytes, data.sublist(5000, 6000));
    await ctl({'expire': true, 'cut': 3000000});
    final all = await web.get(Uri.parse(v.url));
    expect(all.bodyBytes.length, data.length);
    expect(all.bodyBytes, data);
    final sub = await web.get(Uri.parse(v.subs.single.$1));
    expect(utf8.decode(sub.bodyBytes), 'WEBVTT\n\n1\n00:00:01.000 --> 00:00:30.000\nOlá, esta é a legenda\n');
  }, skip: !on);

  test('downloads: retomada, fila, uso sem internet e prazo de 30 dias', () async {
    final data = File('${env['MS_LAB']}/media/a.mp4').readAsBytesSync();
    final d = ana.downloads, t = ana.catalog['m1']!, f = t.files.first;
    final farol = ana.catalog['t50']!;
    // O computador do HD está desligado: fica esperando e não segura a fila.
    await d.add(ana.catalog['m2']!, null, FileRef.fromMap({...f.toMap(), 'k': 'pc:nenhum'}));
    await until(() => d.items.first.error != null);
    expect(d.items.first.state, DownloadState.waiting);
    await d.add(t, null, f);
    await d.add(farol, farol.episode('s1e1'), farol.episode('s1e1')!.files.first);
    await until(() => d.find('m1', 'm')!.done && d.find('t50', 's1e1')!.done);
    final v = await ana.resolve(f);
    expect(File(v.url).readAsBytesSync(), data);
    expect(File.fromUri(Uri.parse(v.subs.single.$1)).readAsStringSync(), contains('Olá, esta é a legenda'));

    // Reaberto sem internet: a lista e o vídeo continuam lá.
    final again = App()..prefs = ana.prefs;
    await again.downloads.open(d.dir);
    expect((await again.resolve(f)).url, v.url);
    expect(again.downloads.target(again.downloads.find('t50', 's1e1')!)!.files.single.id, farol.episode('s1e1')!.files.first.id);

    // Parado no meio: continua do ponto em que estava. O começo trocado prova isso.
    final e2 = farol.episode('s1e2')!;
    ana.offline = true;
    await d.add(farol, e2, e2.files.first);
    final half = d.find('t50', 's1e2')!;
    File('${d.dir.path}/${half.id}.mp4.part').writeAsBytesSync(List.filled(1000000, 7));
    ana.offline = false;
    await d.work();
    expect(half.done, isTrue);
    final got = File(ana.downloads.local(e2.files.first)!.url).readAsBytesSync();
    expect(got.length, data.length);
    expect([got[999999], got.sublist(1000000)], [7, data.sublist(1000000)]);

    // Cancelado no meio: não sobra arquivo.
    final e3 = farol.episode('s1e3')!;
    await d.add(farol, e3, e3.files.first);
    final gone = d.find('t50', 's1e3')!;
    await until(() => gone.received > 0);
    await d.remove(gone);
    await d.work();
    await until(() => !d.dir.listSync().any((x) => x.path.contains(gone.id)));
    expect(gone.done, isFalse);

    // 29 dias fica; 30 dias apaga o vídeo e a legenda.
    int ago(int days) => DateTime.now().subtract(Duration(days: days)).millisecondsSinceEpoch;
    d.find('m1', 'm')!.doneAt = ago(30);
    half.doneAt = ago(29);
    await d.cleanup();
    expect([d.find('m1', 'm'), File(v.url).existsSync(), d.local(f)], [null, false, null]);
    expect([half.daysLeft, d.local(e2.files.first) != null], [1, true]);
    await d.clear();
    expect([for (final x in d.dir.listSync()) x.path.split('/').last], ['downloads.json']);
  }, skip: !on, timeout: const Timeout(Duration(minutes: 2)));

  test('HD do computador: outro aparelho toca, e só o que está nas pastas', () async {
    final hd = Directory('${env['MS_LAB']}/hd')..createSync();
    Directory('${hd.path}/Séries/Oficina/Temporada 2').createSync(recursive: true);
    File('${env['MS_LAB']}/media/a.mp4').copySync('${hd.path}/Séries/Oficina/Temporada 2/01.mp4');
    File('${env['MS_LAB']}/media/a.mp4').copySync('${hd.path}/Cidade de Vidro (2021).mp4');
    File('${hd.path}/senha.txt').writeAsStringSync('segredo');
    await dono.setHdFolders([hd.path]);
    await until(() => !dono.syncing && dono.lastSync.contains('HD:'));
    expect({for (final f in dono.catalog['m1']!.files) f.isDrive}, {true, false});
    expect(dono.catalog['t52']!.seasons, [1, 2]);
    expect(dono.catalog['m1']!.files.firstWhere((f) => !f.isDrive).measured, greaterThan(0), reason: 'lida do próprio arquivo');
    await ana.refreshCatalog();
    final f = ana.catalog['m1']!.files.firstWhere((f) => !f.isDrive);
    final v = await ana.resolve(f);
    final r = await web.get(Uri.parse(v.url), headers: {'range': 'bytes=-500'});
    expect([r.statusCode, r.bodyBytes.length], [206, 500]);
    final base = v.url.substring(0, v.url.indexOf('/f/'));
    final root = f.id.split('/').first, token = dono.server.token;
    Future<int> code(String id, String t) async =>
        (await web.get(Uri.parse('$base/f/${LocalServer.encodeId(id)}/$t/x.mp4'))).statusCode;
    expect(await code(f.id, 'errado'), 403);
    expect(await code('$root/senha.txt', token), 404);
    expect(await code('$root/../media/a.mp4', token), 404);
    await dono.setHdFolders([]);
    expect(dono.catalog['t52']!.seasons, [1]);
    expect(dono.catalog['m1']!.files.single.isDrive, isTrue);
  }, skip: !on);

  group('TV', () {
    late List<CastDevice> tvs;
    late String host;
    Future<Map> tv() async => jsonDecode((await web.get(Uri.parse('http://$host:9600/state'))).body) as Map;
    CastMedia media(Playable v, {int start = 0}) => CastMedia(v.url, 'Cidade & <Vidro>', 'video/mp4',
        subUrl: v.subs.first.$1, start: Duration(seconds: start), duration: const Duration(seconds: 90));

    test('acha Chromecast e Smart TV na rede', () async {
      tvs = await Discovery.search(web).toList();
      expect({for (final d in tvs) d.name}, {'Chromecast do Quarto', 'TV da Sala (Samsung)'});
      host = tvs.first.host;
    }, skip: !on);

    for (final kind in [CastKind.chromecast, CastKind.dlna]) {
      test('controla $kind', () async {
        final d = tvs.firstWhere((x) => x.kind == kind);
        final s = kind == CastKind.chromecast ? ChromecastSession(d) : DlnaSession(d, web);
        await s.connect();
        await s.load(media(await ana.resolve(ana.catalog['m1']!.files.first, forHost: d.host), start: 40));
        await until(() => s.last.state == CastState.playing && s.last.position.inSeconds >= 40);
        final k = kind == CastKind.chromecast ? 'cc' : 'dl';
        var st = (await tv())[k] as Map;
        expect(st['probe'].take(2), [206, 1000]);
        if (k == 'cc') expect(st['sub'], contains('Olá'));
        if (k == 'dl') expect(st['head'][1], isNotNull);
        await s.pause();
        await until(() => s.last.state == CastState.paused);
        await s.play();
        await s.setVolume(0.3);
        await s.seek(const Duration(seconds: 88));
        await until(() => s.last.state == CastState.ended);
        st = (await tv())[k] as Map;
        expect('${st['vol']}', k == 'cc' ? '0.3' : '30');
        await s.stop();
        await s.dispose();
      }, skip: !on);
    }
  });
}
