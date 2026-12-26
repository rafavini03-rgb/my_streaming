import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'config.dart';
import 'downloads.dart';
import 'drive.dart';
import 'firebase.dart';
import 'google_login.dart';
import 'local_server.dart';
import 'models.dart';
import 'music.dart';
import 'sync.dart';
import 'tmdb.dart';
import 'versions.dart';

enum Stage { starting, login, verify, waiting, profiles, home }

class Suggestion {
  final String id, email, profile, text, status, date;
  const Suggestion(this.id, this.email, this.profile, this.text, this.status, this.date);
}

/// Um vídeo pronto para tocar, com as legendas que vieram junto.
class Playable {
  final String url;
  final List<(String, String)> subs; // (endereço, nome)
  const Playable(this.url, this.subs);
}

class PlayTarget {
  final Title title;
  final Episode? episode;
  final Progress? progress;
  const PlayTarget(this.title, this.episode, this.progress);
  String get key => episode?.key ?? 'm';
  List<FileRef> get files => episode?.files ?? title.files;
  String get label => episode == null ? title.name : '${title.name} · T${episode!.s}:E${episode!.number} ${episode!.title}';
}

/// Estado do aplicativo inteiro. As telas só leem daqui e chamam estes métodos.
class App extends ChangeNotifier {
  final http.Client client = http.Client();
  final LocalServer server = LocalServer();
  late final Downloads downloads = Downloads(this);
  late SharedPreferences prefs;
  late Directory dir;
  Stage stage = Stage.starting;
  AppConfig? config;
  FirebaseAuthApi? auth;
  Firestore? db;
  bool admin = false;
  bool offline = false;
  String version = '1.0.0';

  Map<String, Title> catalog = {};
  String? _catalogCursor;
  List<Profile> profiles = [];
  Profile? profile;
  Map<String, TitleState> states = {};
  String? _stateCursor;
  Map<String, UserList> lists = {};

  // Configuração do acervo, visível só para contas liberadas.
  String tmdbKey = '', serviceAccount = '';
  List<Map<String, String>> folders = []; // pastas do Drive
  DriveClient? _drive;
  Map<String, Map<String, dynamic>> servers = {};
  Map<String, dynamic>? update; // versão nova disponível

  String syncStatus = '';
  String lastSync = '';
  bool syncing = false;
  Timer? _poll, _syncTimer;
  int _ticks = 0;
  List<Map<String, dynamic>> _outbox = [];
  bool _flushing = false;

  String get email => auth?.session?.email ?? '';
  String get uid => auth!.session!.uid;
  bool get isPc => Platform.isWindows || Platform.isLinux || Platform.isMacOS;
  bool get libraryReady => tmdbKey.isNotEmpty;

  // ───────────── Início e contas ─────────────

  Future<void> boot() async {
    prefs = await SharedPreferences.getInstance();
    final override = Platform.isLinux ? Platform.environment['MS_DATA'] : null;
    dir = override != null ? Directory(override) : await getApplicationSupportDirectory();
    await dir.create(recursive: true);
    // No Windows fica na pasta local, para não ir junto em perfis de rede.
    final base = Platform.isWindows ? await getApplicationCacheDirectory() : dir;
    await downloads.open(Directory(p.join(base.path, 'downloads')));
    try {
      version = (await PackageInfo.fromPlatform()).version;
    } catch (_) {}
    final code = prefs.getString('config');
    config = AppConfig.builtin ?? (code == null ? null : AppConfig.fromCode(code));
    if (config == null) return _go(Stage.login); // a tela de login pede a ligação
    _connect();
    final s = prefs.getStringList('session');
    if (s == null) return _go(Stage.login);
    await auth!.restore(s[0], s[1], s[2]);
    try {
      await enter();
    } catch (_) {
      _go(Stage.login);
    }
  }

  void _connect() {
    auth = FirebaseAuthApi(config!, client);
    db = Firestore(config!, auth!, client);
  }

  void _go(Stage s) {
    stage = s;
    notifyListeners();
  }

  Future<void> saveConfig(AppConfig c) async {
    config = c;
    await prefs.setString('config', c.toCode());
    _connect();
    _go(Stage.login);
  }

  Future<void> forgetConfig() async {
    await prefs.remove('config');
    config = AppConfig.builtin;
    if (config != null) _connect();
    _go(Stage.login);
  }

  Future<void> login(String email, String password, {required bool create}) async {
    create ? await auth!.signUp(email.trim(), password) : await auth!.signIn(email.trim(), password);
    final s = auth!.session!;
    await prefs.setStringList('session', [s.uid, s.email, s.refreshToken]);
    await enter();
  }

  GoogleLogin? googleLogin; // em andamento no navegador

  /// Falso se a pessoa desistiu.
  Future<bool> loginWithGoogle(Future<bool> Function(Uri) open) async {
    googleLogin?.cancel();
    final g = googleLogin = GoogleLogin(config!);
    notifyListeners();
    try {
      final s = await g.run(open);
      if (s == null || g != googleLogin) return false;
      await auth!.restore(s.uid, s.email, s.refreshToken);
      await auth!.refresh();
      await prefs.setStringList('session', [s.uid, s.email, s.refreshToken]);
      await enter();
      return true;
    } finally {
      if (g == googleLogin) googleLogin = null;
      notifyListeners();
    }
  }

  /// Confere e-mail confirmado e liberação, e abre os perfis.
  Future<void> enter() async {
    try {
      if (!await auth!.emailVerified()) return _go(Stage.verify);
      if (!await _loadSecrets()) return _go(Stage.waiting);
      try {
        await db!.get('admin/ping');
        admin = true;
      } on ApiException catch (e) {
        if (!e.denied) rethrow;
        admin = false;
      }
      await prefs.setBool('admin', admin);
      offline = false;
    } on ApiException catch (e) {
      // Conta apagada ou senha trocada: precisa entrar de novo.
      if (e.status == 400 || e.status == 401) return signOut();
      if (!_enterOffline()) rethrow;
    } catch (_) {
      if (!_enterOffline()) return _go(Stage.login);
    }
    await _loadCache();
    if (!offline) {
      await loadProfiles();
      unawaited(_firstLoad());
    }
    _startTimers();
    unawaited(downloads.work());
    _go(Stage.profiles);
  }

  /// Sem internet: usa o que já estava salvo neste aparelho.
  bool _enterOffline() {
    final saved = prefs.getString('profiles');
    if (saved == null) return false;
    profiles = [for (final m in jsonDecode(saved) as List) Profile.fromMap((m as Map)['id'] as String, m)];
    admin = prefs.getBool('admin') ?? false;
    offline = true;
    return true;
  }

  Future<void> signOut() async {
    _poll?.cancel();
    _syncTimer?.cancel();
    await downloads.clear();
    await server.stop();
    for (final k in ['session', 'profiles', 'admin', 'versions']) {
      await prefs.remove(k);
    }
    for (final f in dir.listSync().whereType<File>()) {
      final n = p.basename(f.path);
      if (n == 'catalog.json' || n == 'outbox.json' || n.startsWith('state_')) f.deleteSync();
    }
    auth?.session = null;
    admin = false;
    catalog = {};
    _catalogCursor = null;
    states = {};
    lists = {};
    profiles = [];
    profile = null;
    _outbox = [];
    _drive = null;
    tmdbKey = serviceAccount = '';
    folders = [];
    servers = {};
    _go(Stage.login);
  }

  Future<bool> _loadSecrets() async {
    try {
      final d = await db!.get('secrets/app');
      final m = d?.data ?? const {};
      tmdbKey = m['tmdb'] as String? ?? '';
      folders = [for (final f in m['folders'] as List? ?? const []) Map<String, String>.from(f as Map)];
      final sa = m['sa'] as String? ?? '';
      if (sa != serviceAccount) {
        serviceAccount = sa;
        _drive = sa.isEmpty ? null : DriveClient(sa, client);
      }
      return true;
    } on ApiException catch (e) {
      if (e.denied) return false;
      rethrow;
    }
  }

  Future<void> _firstLoad() async {
    try {
      await refreshCatalog(overlap: true);
      await _loadServers();
      await _checkUpdate();
    } catch (_) {
      offline = true;
      notifyListeners();
    }
    await startHdServer();
    if (admin) unawaited(syncLibrary());
  }

  void _startTimers() {
    _poll?.cancel();
    _syncTimer?.cancel();
    _poll = Timer.periodic(const Duration(seconds: 60), (_) => refreshAll());
    _syncTimer = Timer.periodic(const Duration(minutes: 10), (_) {
      if (admin && !offline) syncLibrary();
    });
  }

  /// Traz o que mudou em outros aparelhos. Roda sozinho a cada minuto.
  Future<void> refreshAll() async {
    if (auth?.session == null) return;
    try {
      _ticks++;
      if (offline) await _loadSecrets();
      await refreshCatalog();
      if (profile != null) await _refreshStates();
      await _flush();
      if (_ticks % 5 == 0) {
        await _loadServers();
        if (server.roots.isNotEmpty) await _announce();
      }
      if (_ticks % 30 == 0) {
        await _loadSecrets();
        await _checkUpdate();
      }
      if (offline) {
        offline = false;
        notifyListeners();
      }
    } on ApiException catch (e) {
      if (e.denied) {
        // O dono retirou o acesso desta conta.
        _poll?.cancel();
        _syncTimer?.cancel();
        _go(Stage.waiting);
      }
    } catch (_) {
      if (!offline) {
        offline = true;
        notifyListeners();
      }
    }
  }

  // ───────────── Catálogo ─────────────

  File _file(String name) => File(p.join(dir.path, name));

  Future<void> _writing = Future.value();

  /// Uma gravação por vez, e sempre em um arquivo novo que depois troca de
  /// nome, para o app fechado no meio não deixar um arquivo pela metade.
  Future<void> _write(String name, Object data) {
    final text = jsonEncode(data);
    return _writing = _writing.then((_) async {
      final tmp = _file('$name.tmp');
      await tmp.writeAsString(text, flush: true);
      await tmp.rename(_file(name).path);
    }).catchError((Object e) => debugPrint('gravação: $e'));
  }

  Future<Map?> _read(String name) async {
    try {
      return jsonDecode(await _file(name).readAsString()) as Map;
    } catch (_) {
      return null;
    }
  }

  Future<void> _loadCache() async {
    final m = await _read('catalog.json');
    if (m != null && m['project'] == config!.projectId) {
      _catalogCursor = m['cursor'] as String?;
      catalog = {
        for (final e in (m['titles'] as Map).entries) e.key as String: Title.fromMap(e.key as String, e.value as Map)
      };
    }
    _outbox = [for (final x in (await _read('outbox.json'))?['w'] as List? ?? const []) Map<String, dynamic>.from(x as Map)];
  }

  Future<void> _saveCatalog() => _write('catalog.json', {
        'project': config!.projectId,
        'cursor': _catalogCursor,
        'titles': {for (final t in catalog.values) t.id: {...t.toMap(), '_ut': t.updateTime}},
      });

  Future<void> refreshCatalog({bool overlap = false}) async {
    var since = _catalogCursor;
    if (overlap && since != null) {
      since = DateTime.parse(since).subtract(const Duration(minutes: 2)).toUtc().toIso8601String();
    }
    final docs = await db!.changedSince('titles', since);
    if (docs.isEmpty) return;
    for (final d in docs) {
      catalog[d.id] = Title.fromMap(d.id, d.data, updateTime: d.updateTime);
      _catalogCursor = d.data['at'] as String;
    }
    await _saveCatalog();
    notifyListeners();
  }

  /// Títulos que o perfil atual pode ver, os mais novos primeiro.
  List<Title> get titles => catalog.values.where((t) => !t.deleted && (!(profile?.kids ?? false) || t.forKids)).toList()
    ..sort((a, b) => b.addedAt != a.addedAt ? b.addedAt.compareTo(a.addedAt) : a.name.compareTo(b.name));

  List<Saga> get sagas => Saga.of(titles);

  /// Procura arquivos novos no Drive e no HD deste computador.
  Future<void> syncLibrary() async {
    if (syncing || !admin || db == null) return;
    if (!libraryReady) {
      lastSync = 'Falta a chave do TMDB';
      return notifyListeners();
    }
    syncing = true;
    final notes = <String>[];
    void status(String s) {
      syncStatus = s;
      notifyListeners();
    }

    status('Atualizando o catálogo');
    try {
      await refreshCatalog();
      final overrides = {
        for (final d in await db!.list('overrides')) d.data['key'] as String: d.data['imdb'] as String
      };
      final sync = CatalogSync(db!, Tmdb(tmdbKey, client), onStatus: status, probe: probeFile);
      if (_drive != null) {
        try {
          status('Lendo o Google Drive');
          final files = <ScannedFile>[];
          final ids = <String>{};
          for (final f in folders) {
            for (final x in await _drive!.listTree(f['id']!)) {
              if (ids.add(x.id)) files.add(x);
            }
          }
          notes.add('Drive: ${await sync.run('drive', files, catalog, overrides)}');
        } on ApiException catch (e) {
          notes.add(e.notFound
              ? 'Drive: uma pasta não está compartilhada com ${_drive!.email}'
              : 'Drive: ${e.code}');
        }
      }
      if (server.roots.isNotEmpty) {
        try {
          status('Lendo as pastas do computador');
          notes.add('HD: ${await sync.run(_hdScope, await LocalServer.scan(server.roots), catalog, overrides)}');
        } on FileSystemException catch (e) {
          notes.add('HD: não encontrei a pasta ${e.path}. O catálogo foi mantido.');
        }
      }
      await _saveCatalog();
    } catch (e) {
      notes.add('Não consegui atualizar agora. Tento de novo em 10 minutos.');
      debugPrint('sync: $e');
    }
    final now = DateTime.now();
    lastSync = '${'${now.hour}'.padLeft(2, '0')}:${'${now.minute}'.padLeft(2, '0')} · ${notes.isEmpty ? 'nenhuma pasta configurada' : notes.join(' · ')}';
    syncing = false;
    status('');
  }

  Future<int> probeFile(String id) async {
    final f = server.resolve(id);
    return f == null ? 0 : probeQuality(f);
  }

  /// Títulos que o TMDB não reconheceu. Shows ficam de fora, porque muitos nem
  /// existem lá; o lápis na página do show ainda permite escolher um. Só o dono resolve.
  List<Title> get unidentified => admin ? [for (final t in titles) if (!t.identified && !t.isShow) t] : const [];

  Future<List<TmdbHit>> searchTmdb(String text) {
    if (!libraryReady) throw ApiException(0, 'Salve antes a chave do TMDB, em Acervo.');
    return Tmdb(tmdbKey, client).search(text);
  }

  /// Troca a identificação de um título pela escolhida: o código do IMDb ou o
  /// de um resultado da pesquisa. Falso quando os arquivos estão no HD de outro
  /// computador, que aplica a mudança na próxima busca dele.
  Future<bool> fixTitle(Title t, String chosen) async {
    final m = await Tmdb(tmdbKey, client).resolve(chosen);
    if (m == null) throw ApiException(404, 'Código não encontrado');
    for (final k in t.keys) {
      await db!.set('overrides/${sha1.convert(utf8.encode(k))}', {'key': k, 'imdb': chosen});
    }
    while (syncing) {
      await Future.delayed(const Duration(milliseconds: 200)); // a busca em curso não viu a escolha
    }
    await syncLibrary();
    final now = catalog['${m.$1 ? 't' : 'm'}${m.$2}'];
    return now != null && !now.deleted && t.keys.every(now.keys.contains);
  }

  Future<List<ShowArt>> searchShowArt(String text) => MusicCatalog(client).search(text);

  Future<void> setShowArt(String id, ShowArt a) async {
    await refreshCatalog(); // outro aparelho pode ter mudado o título agora
    final now = catalog[id];
    if (now == null || now.deleted) throw ApiException(404, 'Este show saiu do acervo.');
    final t = Title.fromMap(id, now.toMap(), updateTime: now.updateTime);
    MusicCatalog.apply(t, a);
    await CatalogSync(db!, Tmdb(tmdbKey, client)).save(t, catalog);
    await _saveCatalog();
    notifyListeners();
  }

  Future<void> saveLibrary({required String tmdb, required String sa, required List<Map<String, String>> drive}) async {
    if (tmdb.isNotEmpty) await Tmdb(tmdb, client).check();
    if (sa.isNotEmpty) {
      final d = DriveClient(sa, client);
      for (final f in drive) {
        try {
          f['name'] = await d.folderName(f['id']!);
        } on ApiException catch (e) {
          if (e.notFound) throw ApiException(404, 'Compartilhe a pasta com ${d.email} e tente de novo.');
          rethrow;
        }
      }
    }
    await db!.set('secrets/app', {'tmdb': tmdb, 'sa': sa, 'folders': drive});
    await _loadSecrets();
    notifyListeners();
    unawaited(syncLibrary());
  }

  // ───────────── HD deste computador ─────────────

  String get serverId => prefs.getString('serverId') ?? '';
  String get _hdScope => 'hd:$serverId';
  List<String> get hdFolders => prefs.getStringList('hdRoots') ?? const [];

  Future<void> setHdFolders(List<String> paths) async {
    await prefs.setStringList('hdRoots', paths);
    if (serverId.isEmpty) await prefs.setString('serverId', randomToken(6).replaceAll(RegExp('[-_]'), 'a'));
    if (!prefs.containsKey('serverToken')) await prefs.setString('serverToken', randomToken());
    final hadRoots = server.roots.isNotEmpty;
    await startHdServer();
    if (paths.isEmpty && hadRoots) {
      // Última pasta retirada: tira do catálogo o que vinha deste computador.
      await CatalogSync(db!, Tmdb(tmdbKey, client)).run(_hdScope, const [], catalog, const {});
      await db!.delete('servers/$serverId');
      await _saveCatalog();
    }
    notifyListeners();
    unawaited(syncLibrary());
  }

  Future<void> startHdServer() async {
    server.roots = {for (final f in hdFolders) LocalServer.rootCode(f): f};
    server.token = prefs.getString('serverToken') ?? '';
    if (server.roots.isEmpty || !admin) return;
    await server.start();
    await _announce();
  }

  Future<void> _announce() async {
    try {
      await db!.set('servers/$serverId', {
        'name': Platform.localHostname,
        'urls': [for (final ip in await LocalServer.addresses()) 'http://$ip:${server.port}'],
        'token': server.token,
        'seen': DateTime.now().millisecondsSinceEpoch,
      });
    } catch (_) {}
  }

  Future<void> _loadServers() async => servers = {for (final d in await db!.list('servers')) d.id: d.data};

  Future<String?> _reach(Map<String, dynamic> s) async {
    final done = Completer<String?>();
    final urls = [for (final u in s['urls'] as List) '$u'];
    var left = urls.length;
    if (left == 0) return null;
    for (final u in urls) {
      client.get(Uri.parse('$u/ping')).timeout(const Duration(seconds: 4)).then((r) {
        if (r.body == 'meu-streaming' && !done.isCompleted) done.complete(u);
      }, onError: (_) {}).whenComplete(() {
        if (--left == 0 && !done.isCompleted) done.complete(null);
      });
    }
    return done.future;
  }

  /// Transforma um arquivo do catálogo em um endereço que toca.
  /// [forHost]: endereço da TV, quando o vídeo vai para ela.
  /// Um vídeo já baixado toca direto do aparelho, a não ser com [saved] falso.
  Future<Playable> resolve(FileRef f, {String? forHost, bool saved = true}) async {
    final kept = forHost == null && saved ? downloads.local(f) : null;
    if (kept != null) return kept;
    if (!server.running) await server.start();
    var self = 'http://127.0.0.1:${server.port}';
    if (forHost != null) {
      final ips = await LocalServer.addresses(near: forHost);
      if (ips.isEmpty) throw ApiException(0, 'Conecte este aparelho ao Wi-Fi da TV.');
      self = 'http://${ips.first}:${server.port}';
    }
    if (f.isDrive) {
      if (_drive == null) await _loadSecrets(); // o dono pode ter configurado agora
      final d = _drive;
      if (d == null) throw ApiException(0, 'O Google Drive ainda não foi configurado.');
      Future<Map<String, String>> headers({bool force = false}) async =>
          {'authorization': 'Bearer ${await d.token(force: force)}'};
      return Playable('$self${server.addRelay(RelaySource(d.mediaUri(f.id), headers, f.name))}', [
        for (final s in f.subs)
          if (_textSub(s.name))
            ('$self${server.addRelay(RelaySource(d.mediaUri(s.id), headers, s.name, subtitle: true))}', _subLabel(s))
      ]);
    }
    String base, token;
    if (f.scope == _hdScope && server.roots.isNotEmpty) {
      base = self;
      token = server.token;
    } else {
      var s = servers[f.scope.substring(3)];
      var url = s == null ? null : await _reach(s);
      if (url == null) {
        await _loadServers();
        s = servers[f.scope.substring(3)];
        url = s == null ? null : await _reach(s);
      }
      if (url == null) {
        throw ApiException(0, 'O computador${s == null ? '' : ' ${s['name']}'} com este vídeo está desligado ou em outra rede.');
      }
      base = url;
      token = s!['token'] as String;
    }
    return Playable(server.fileUrl(base, f.id, token, f.name), [
      for (final s in f.subs)
        if (_textSub(s.name))
          (
            '$self${server.addRelay(RelaySource(Uri.parse(server.fileUrl(base, s.id, token, s.name)), ({bool force = false}) async => {}, s.name, subtitle: true))}',
            _subLabel(s)
          )
    ]);
  }

  // ───────────── Versões do mesmo título ─────────────

  Map<String, dynamic> get _choices => jsonDecode(prefs.getString('versions') ?? '{}') as Map<String, dynamic>;

  /// Guarda a versão escolhida, só neste aparelho: o 4K do computador não
  /// serve necessariamente para o celular. Em séries vale para os outros episódios.
  Future<void> chooseVersion(Title t, FileRef f, {bool tv = false}) async {
    await prefs.setString('versions', jsonEncode({..._choices, '${tv ? 'tv:' : ''}${t.id}': ['${f.scope}/${f.id}', f.version]}));
    notifyListeners();
  }

  /// Os arquivos na ordem em que devem ser tentados.
  List<FileRef> versions(PlayTarget t, {bool tv = false}) {
    final all = rankFiles(t.files, tv: tv);
    if (all.length < 2) return all;
    final kept = tv ? null : all.where((f) => downloads.local(f) != null).firstOrNull;
    final c = _choices['${tv ? 'tv:' : ''}${t.title.id}'] as List?;
    final chosen = c == null
        ? null
        : all.where((f) => '${f.scope}/${f.id}' == c[0]).firstOrNull ?? all.where((f) => f.version == c[1]).firstOrNull;
    final first = offline ? kept ?? chosen : chosen ?? kept; // o que está no aparelho não gasta internet
    return first == null ? all : [first, for (final f in all) if (f != first) f];
  }

  /// Abre o primeiro arquivo que responder. O computador desligado não impede
  /// de assistir quando o mesmo vídeo também está no Drive.
  Future<(FileRef, Playable)> openFirst(List<FileRef> files, {String? forHost}) async {
    Object? first;
    for (final f in files) {
      try {
        return (f, await resolve(f, forHost: forHost));
      } catch (e) {
        first ??= e;
      }
    }
    throw first ?? ApiException(404, 'Este vídeo saiu do acervo.');
  }

  static bool _textSub(String n) => n.toLowerCase().endsWith('.srt') || n.toLowerCase().endsWith('.vtt');
  static String _subLabel(SubRef s) => s.lang.isEmpty ? 'Legenda' : 'Legenda (${s.lang})';

  // ───────────── Perfis ─────────────

  String get _user => 'users/$uid';

  Future<void> loadProfiles() async {
    profiles = [for (final d in await db!.list('$_user/profiles')) Profile.fromMap(d.id, d.data)];
    await prefs.setString('profiles', jsonEncode([for (final x in profiles) {...x.toMap(), 'id': x.id}]));
  }

  Future<void> saveProfile(String? id, String name, int color, bool kids) async {
    await db!.set('$_user/profiles/${id ?? randomToken(9)}', Profile('', name, color, kids).toMap());
    await loadProfiles();
    if (profile != null) profile = profiles.where((x) => x.id == profile!.id).firstOrNull ?? profile;
    notifyListeners();
  }

  Future<void> deleteProfile(String id) async {
    for (final c in ['state', 'lists']) {
      for (final d in await db!.list('$_user/profiles/$id/$c')) {
        await db!.delete(d.path);
      }
    }
    await db!.delete('$_user/profiles/$id');
    await loadProfiles();
    notifyListeners();
  }

  String get _profilePath => '$_user/profiles/${profile!.id}';
  String get _stateFile => 'state_${profile!.id}.json';

  Future<void> selectProfile(Profile x) async {
    profile = x;
    states = {};
    lists = {};
    _stateCursor = null;
    final m = await _read(_stateFile);
    if (m != null) {
      _stateCursor = m['cursor'] as String?;
      states = {for (final e in (m['s'] as Map).entries) e.key as String: TitleState.fromMap(e.value as Map)};
      lists = {for (final e in (m['l'] as Map).entries) e.key as String: UserList(e.key as String, e.value['name'] as String, [for (final i in e.value['items'] as List) '$i'])};
    }
    _go(Stage.home);
    if (!offline) {
      await _refreshStates().catchError((_) {});
    }
  }

  void switchProfile() {
    profile = null;
    _go(Stage.profiles);
  }

  Future<void> _saveStates() => _write(_stateFile, {
        'cursor': _stateCursor,
        's': {for (final e in states.entries) e.key: e.value.toMap()},
        'l': {for (final l in lists.values) l.id: {'name': l.name, 'items': l.items}},
      });

  Future<void> _refreshStates() async {
    final who = profile!.id;
    final docs = await db!.changedSince('$_profilePath/state', _stateCursor);
    final remote = await db!.list('$_profilePath/lists');
    if (profile?.id != who) return; // trocou de perfil enquanto carregava
    for (final d in docs) {
      final s = TitleState.fromMap(d.data);
      // Vale o progresso mais recente entre este aparelho e os outros.
      final savedAt = DateTime.parse(d.data['at'] as String).millisecondsSinceEpoch;
      states[d.id]?.progress.forEach((k, mine) {
        if (mine.at > (s.progress[k]?.at ?? savedAt)) s.progress[k] = mine;
      });
      states[d.id] = s;
      _stateCursor = d.data['at'] as String;
    }
    if (!_outbox.any((w) => (w['path'] as String).contains('/lists/'))) {
      lists = {for (final d in remote) d.id: UserList(d.id, d.data['name'] as String? ?? '', [for (final i in d.data['items'] as List? ?? const []) '$i'])};
    }
    await _saveStates();
    notifyListeners();
  }

  TitleState stateOf(String id) => states[id] ?? TitleState();

  Future<void> _change(String titleId, void Function(TitleState) local, Map<String, dynamic> remote) async {
    local(states[titleId] ??= TitleState());
    notifyListeners();
    unawaited(_saveStates());
    await _queue('$_profilePath/state/$titleId', remote, stamp: true);
  }

  Future<void> setFavorite(String id, bool v) => _change(id, (s) => s.favorite = v, {'fav': v});
  Future<void> setLike(String id, int v) => _change(id, (s) => s.like = v, {'like': v});
  Future<void> setProgress(String id, String key, Duration pos, Duration dur) {
    final x = Progress(pos.inSeconds, dur.inSeconds, DateTime.now().millisecondsSinceEpoch);
    return _change(id, (s) => s.progress[key] = x, {'p.$key': x.toMap()});
  }

  /// Tira o título de "Continuar assistindo".
  Future<void> clearProgress(String id) => _change(id, (s) => s.progress.clear(), {'p': <String, dynamic>{}});

  Future<void> saveList(UserList l) async {
    lists[l.id] = l;
    notifyListeners();
    unawaited(_saveStates());
    await _queue('$_profilePath/lists/${l.id}', {'name': l.name, 'items': l.items});
  }

  Future<void> removeList(String id) async {
    lists.remove(id);
    notifyListeners();
    unawaited(_saveStates());
    await _queue('$_profilePath/lists/$id', {}, delete: true);
  }

  /// Gravações passam por uma fila: sem internet, seguem quando ela voltar.
  Future<void> _queue(String path, Map<String, dynamic> data, {bool stamp = false, bool delete = false}) async {
    final fields = data.keys.toSet();
    _outbox.removeWhere((w) => w['path'] == path && w['busy'] != true && (delete || fields.containsAll((w['data'] as Map).keys.cast<String>())));
    _outbox.add({'path': path, 'data': data, 'stamp': stamp, 'delete': delete});
    await _flush();
  }

  Future<void> _flush() async {
    if (_flushing) return;
    _flushing = true;
    try {
      while (_outbox.isNotEmpty) {
        final w = _outbox.first..['busy'] = true;
        try {
          if (w['delete'] == true) {
            await db!.delete(w['path'] as String);
          } else {
            await db!.set(w['path'] as String,
                {...Map<String, dynamic>.from(w['data'] as Map), if (w['stamp'] == true) 'at': const ServerTime()},
                merge: true);
          }
          _outbox.remove(w);
        } on ApiException catch (e) {
          if (e.status == 400 || e.denied) {
            _outbox.remove(w); // nunca vai ser aceita
          } else {
            w.remove('busy');
            break;
          }
        } catch (_) {
          w.remove('busy');
          break;
        }
      }
    } finally {
      _flushing = false;
      await _write('outbox.json', {'w': [for (final w in _outbox) {...w}..remove('busy')]});
    }
  }

  // ───────────── O que assistir ─────────────

  /// Por onde começar: continua o que parou, ou o próximo episódio.
  PlayTarget? target(Title t) {
    final s = stateOf(t.id);
    if (!t.isSeries) {
      final x = s.progress['m'];
      return t.files.isEmpty ? null : PlayTarget(t, null, x != null && x.done ? null : x);
    }
    if (t.episodes.isEmpty) return null;
    String? lastKey;
    s.progress.forEach((k, v) {
      if (lastKey == null || v.at > s.progress[lastKey]!.at) lastKey = k;
    });
    var ep = lastKey == null ? null : t.episode(lastKey!);
    if (ep == null) return PlayTarget(t, t.episodes.first, null);
    final x = s.progress[ep.key]!;
    if (!x.done) return PlayTarget(t, ep, x);
    ep = t.nextAfter(ep) ?? t.episodes.first;
    final y = s.progress[ep.key];
    return PlayTarget(t, ep, y != null && y.done ? null : y);
  }

  List<Title> get continueWatching {
    bool pending(Title t) {
      final s = states[t.id];
      if (s == null || s.progress.isEmpty) return false;
      if (!t.isSeries) return s.progress['m'] != null && s.progress['m']!.started && !s.progress['m']!.done;
      if (!s.progress.values.any((x) => x.started)) return false;
      final last = s.progress.entries.reduce((a, b) => b.value.at > a.value.at ? b : a);
      final ep = t.episode(last.key);
      return ep != null && (!last.value.done || t.nextAfter(ep) != null);
    }

    return titles.where(pending).toList()
      ..sort((a, b) => states[b.id]!.lastWatched.compareTo(states[a.id]!.lastWatched));
  }

  /// "Porque você gostou": pontua gêneros em comum com o que recebeu gostei.
  List<Title> get recommended {
    final score = <String, int>{};
    for (final t in titles) {
      final s = states[t.id];
      if (s == null) continue;
      final w = s.like * 2 + (s.favorite ? 1 : 0);
      for (final g in t.genres) {
        score[g] = (score[g] ?? 0) + w;
      }
    }
    if (!score.values.any((v) => v > 0)) return [];
    double rate(Title t) => t.genres.isEmpty ? 0 : t.genres.fold(0, (a, g) => a + (score[g] ?? 0)) / t.genres.length + t.rating / 10;
    return titles.where((t) => (states[t.id]?.like ?? 0) == 0 && (states[t.id]?.progress.isEmpty ?? true) && t.genres.any((g) => (score[g] ?? 0) > 0)).toList()
      ..sort((a, b) => rate(b).compareTo(rate(a)));
  }

  // ───────────── Contas e sugestões ─────────────

  Future<List<String>> members() async => [for (final d in await db!.list('members')) d.id];
  Future<void> addMember(String email) => db!.set('members/${email.trim().toLowerCase()}', {'since': DateTime.now()});
  Future<void> removeMember(String email) => db!.delete('members/$email');

  Future<void> sendSuggestion(String text) => db!.set('suggestions/${randomToken(12)}', {
        'uid': uid, 'email': email, 'profile': profile?.name ?? '', 'text': text, 'status': 'nova', 'at': const ServerTime(),
      });

  Future<List<Suggestion>> suggestions() async {
    // As regras deixam cada conta ler só as próprias; o dono lê todas.
    final docs = admin ? await db!.list('suggestions') : await db!.mySuggestions(uid);
    return [
      for (final d in docs)
        Suggestion(d.id, d.data['email'] as String, d.data['profile'] as String? ?? '', d.data['text'] as String,
            d.data['status'] as String? ?? 'nova', d.data['at'] as String? ?? '')
    ]..sort((a, b) => b.date.compareTo(a.date));
  }

  Future<void> answerSuggestion(String id, String status) => db!.set('suggestions/$id', {'status': status}, merge: true);
  Future<void> deleteSuggestion(String id) => db!.delete('suggestions/$id');

  Future<void> _checkUpdate() async {
    final m = (await db!.get('meta/app'))?.data;
    final v = m?['version'] as String?;
    update = v != null && _newer(v, version) ? m : null;
    notifyListeners();
  }

  static bool _newer(String a, String b) {
    List<int> n(String s) => [for (final x in s.split('.')) int.tryParse(x) ?? 0, 0, 0];
    final x = n(a), y = n(b);
    for (var i = 0; i < 3; i++) {
      if (x[i] != y[i]) return x[i] > y[i];
    }
    return false;
  }

  Future<void> publishUpdate(String v, String android, String windows) async {
    await db!.set('meta/app', {'version': v, 'android': android, 'windows': windows});
    await _checkUpdate();
  }

  Future<Map<String, dynamic>> publishedUpdate() async => (await db!.get('meta/app'))?.data ?? {};
}

final app = App();
