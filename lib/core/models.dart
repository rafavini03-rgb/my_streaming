import 'config.dart';
import 'parser.dart' show normalize;
import 'versions.dart';

/// Um arquivo de vídeo (ou legenda) em uma das origens.
/// scope: "drive" ou "hd:" seguido do código do computador.
class FileRef {
  final String scope, id, name;
  final int size;
  final List<SubRef> subs;
  final int measured; // resolução lida do próprio vídeo; 0 se não foi possível
  final String? tags; // versão, pelo nome do arquivo e da pasta; nulo em catálogos antigos
  final String? age, folder; // classificação e coleção, pelos nomes e pastas
  const FileRef(this.scope, this.id, this.name, this.size, [this.subs = const [], this.measured = 0, this.tags, this.age, this.folder]);

  factory FileRef.fromMap(Map m) => FileRef(m['k'] as String, m['id'] as String, m['n'] as String,
      (m['z'] as num?)?.toInt() ?? 0, [for (final s in m['subs'] as List? ?? const []) SubRef.fromMap(s as Map)],
      (m['q'] as num?)?.toInt() ?? 0, m['v'] as String?, m['a'] as String?, m['c'] as String?);
  Map<String, dynamic> toMap() =>
      {'k': scope, 'id': id, 'n': name, 'z': size, if (measured > 0) 'q': measured, 'v': ?tags, 'a': ?age, 'c': ?folder, if (subs.isNotEmpty) 'subs': [for (final s in subs) s.toMap()]};

  bool get isDrive => scope == 'drive';
  String get ext => name.contains('.') ? name.split('.').last.toLowerCase() : '';
  @override
  bool operator ==(Object other) => other is FileRef && other.scope == scope && other.id == id;
  @override
  int get hashCode => Object.hash(scope, id);

  FileRef withQuality(int q) => FileRef(scope, id, name, size, subs, q, tags, age, folder);

  /// 2160, 1080, 720… ou 0 quando não dá para saber.
  int get height => measured > 0 ? measured : qualityIn(name);
  String get edition => tags ?? editionIn(name);

  /// "4K · IMAX". O formato só aparece quando não há nada melhor a dizer.
  String get version => [
        if (height > 0) qualityName(height),
        if (edition.isNotEmpty) edition,
        if (height == 0 && edition.isEmpty) ext.toUpperCase(),
      ].join(' · ');
  String get place => isDrive ? 'Google Drive' : 'Computador';

  /// Internet que o vídeo pede, em Mbps, para uma duração em minutos.
  int mbps(int minutes) => minutes <= 0 || size <= 0 ? 0 : (size * 8 / 1e6 / (minutes * 60)).ceil();
}

class SubRef {
  final String id, name, lang;
  const SubRef(this.id, this.name, this.lang);
  factory SubRef.fromMap(Map m) => SubRef(m['id'] as String, m['n'] as String, m['l'] as String? ?? '');
  Map<String, dynamic> toMap() => {'id': id, 'n': name, 'l': lang};
}

class Episode {
  final int s, e;
  String name, overview;
  String? still, airDate;
  int runtime;
  int? last; // último episódio, quando o arquivo tem mais de um
  List<FileRef> files;
  Episode(this.s, this.e,
      {this.last, this.name = '', this.overview = '', this.still, this.airDate, this.runtime = 0, this.files = const []});

  static String keyOf(int s, int e) => 's${s}e$e';
  String get key => keyOf(s, e);
  String get number => last == null ? '$e' : '$e-$last';
  String get title => name.isEmpty ? 'Episódio $number' : name;

  factory Episode.fromMap(Map m) => Episode((m['s'] as num).toInt(), (m['e'] as num).toInt(),
      last: (m['l'] as num?)?.toInt(),
      name: m['n'] as String? ?? '',
      overview: m['o'] as String? ?? '',
      still: m['i'] as String?,
      airDate: m['d'] as String?,
      runtime: (m['r'] as num?)?.toInt() ?? 0,
      files: [for (final f in m['f'] as List? ?? const []) FileRef.fromMap(f as Map)]);
  Map<String, dynamic> toMap() => {
        's': s, 'e': e, 'n': name, 'o': overview, 'i': still, 'd': airDate, 'r': runtime, 'l': ?last,
        'f': [for (final f in files) f.toMap()],
      };
}

class Title {
  final String id;
  final bool isSeries;
  String name, originalName, overview;
  int? year, tmdbId;
  String? imdbId, poster, backdrop;
  int? sagaId; // coleção no TMDB; 0 é nenhuma, nulo é ainda não consultada
  String? saga, sagaPoster;
  String? rated; // classificação no TMDB; vazia é sem informação, nulo é ainda não consultada
  String date; // lançamento, aaaa-mm-dd
  List<String> genres, cast, cats, keys;
  double rating;
  int runtime;
  int addedAt; // ms, muda quando chega arquivo novo
  int metaAt; // ms, última consulta de capas e descrições
  bool deleted;
  List<FileRef> files;
  List<Episode> episodes;
  String at, updateTime;

  Title(this.id, this.isSeries,
      {this.name = '', this.originalName = '', this.overview = '', this.year, this.tmdbId, this.imdbId, this.poster, this.sagaId, this.saga, this.sagaPoster, this.rated, this.date = '',
      this.backdrop, this.genres = const [], this.cast = const [], this.cats = const [], this.keys = const [],
      this.rating = 0, this.runtime = 0, this.addedAt = 0, this.metaAt = 0, this.deleted = false,
      this.files = const [], this.episodes = const [], this.at = '', this.updateTime = ''});

  bool get identified => tmdbId != null;

  static List<String> _strings(dynamic l) => [for (final x in l as List? ?? const []) '$x'];

  factory Title.fromMap(String id, Map m, {String updateTime = ''}) => Title(id, m['tv'] == true,
      name: m['name'] as String? ?? '',
      originalName: m['orig'] as String? ?? '',
      overview: m['ov'] as String? ?? '',
      year: (m['year'] as num?)?.toInt(),
      tmdbId: (m['tmdb'] as num?)?.toInt(),
      imdbId: m['imdb'] as String?,
      poster: m['poster'] as String?,
      backdrop: m['back'] as String?,
      sagaId: (m['sg'] as num?)?.toInt(),
      saga: m['sgn'] as String?,
      sagaPoster: m['sgp'] as String?,
      rated: m['age'] as String?,
      date: m['date'] as String? ?? '',
      genres: _strings(m['genres']),
      cast: _strings(m['cast']),
      cats: _strings(m['cats']),
      keys: _strings(m['keys']),
      rating: (m['rating'] as num?)?.toDouble() ?? 0,
      runtime: (m['rt'] as num?)?.toInt() ?? 0,
      addedAt: (m['added'] as num?)?.toInt() ?? 0,
      metaAt: (m['meta'] as num?)?.toInt() ?? 0,
      deleted: m['del'] == true,
      files: [for (final f in m['files'] as List? ?? const []) FileRef.fromMap(f as Map)],
      episodes: [for (final e in m['eps'] as List? ?? const []) Episode.fromMap(e as Map)],
      at: m['at'] as String? ?? '',
      updateTime: updateTime.isNotEmpty ? updateTime : m['_ut'] as String? ?? '');

  Map<String, dynamic> toMap() => {
        'tv': isSeries, 'name': name, 'orig': originalName, 'ov': overview, 'year': year, 'tmdb': tmdbId,
        'imdb': imdbId, 'poster': poster, 'back': backdrop, 'genres': genres, 'cast': cast, 'cats': cats,
        'keys': keys, 'rating': rating, 'rt': runtime, 'added': addedAt, 'meta': metaAt, 'del': deleted,
        'sg': sagaId, 'sgn': saga, 'sgp': sagaPoster, 'date': date, 'age': rated,
        'files': [for (final f in files) f.toMap()],
        'eps': [for (final e in episodes) e.toMap()],
      };

  /// Classificação indicativa: a escrita no arquivo ou na pasta vale primeiro.
  String get age => allFiles.map((f) => f.age).nonNulls.firstOrNull ?? rated ?? '';

  /// Coleção pela pasta, a mais detalhada entre os arquivos.
  String? get folder => files.map((f) => f.folder).nonNulls.fold(null, (a, b) => a == null || b.length > a.length ? b : a);

  Iterable<FileRef> get allFiles => isSeries ? episodes.expand((e) => e.files) : files;
  List<int> get seasons => ({for (final e in episodes) e.s}.toList()..sort());
  Episode? episode(String key) {
    for (final e in episodes) {
      if (e.key == key) return e;
    }
    return null;
  }

  Episode? nextAfter(Episode e) {
    final i = episodes.indexWhere((x) => x.key == e.key);
    return i < 0 || i + 1 >= episodes.length ? null : episodes[i + 1];
  }

  /// Show de música: pela pasta Shows ou, fora dela, pelo que diz o TMDB.
  bool get isShow =>
      cats.contains('Shows') ||
      !isSeries && genres.contains('Música') && _live.hasMatch(normalize('$name $originalName ${files.map((f) => f.name).join(' ')}'));
  static final _live = RegExp(r'\b(ao vivo|live|in concert|concerto|tour|unplugged|acustico)\b');

  bool get forKids => cats.contains('Infantil') || genres.any((g) => const {'Família', 'Kids', 'Infantil'}.contains(g));
}

/// Filmes da mesma coleção, na ordem de lançamento. A coleção vem da pasta em
/// que os filmes estão ou, sem pasta, do TMDB.
class Saga {
  final String id, name;
  final List<Title> films;
  final List<Saga> parts; // coleções dentro desta: "Marvel" tem "Homem Aranha"
  Saga(this.id, this.name, this.films, [this.parts = const []]);

  /// A capa da coleção no TMDB só serve se a maior parte dos filmes for dela.
  String? get poster {
    final of = [for (final t in films) ?t.sagaPoster];
    return of.where((p) => of.where((x) => x == p).length * 2 > films.length).firstOrNull ?? films.map((t) => t.poster).nonNulls.firstOrNull;
  }

  /// Agrupa os filmes; um filme sozinho ainda não forma uma saga.
  static List<Saga> of(Iterable<Title> titles) {
    final films = [for (final t in titles) if (!t.isSeries && !t.isShow) t];
    // Caminho da pasta de cada filme, sem diferença de acentos e maiúsculas.
    final path = <Title, List<String>>{}, names = <String, String>{};
    for (final t in films) {
      final dirs = t.folder?.split('/');
      if (dirs == null) continue;
      path[t] = [for (final d in dirs) normalize(d)];
      for (var i = 0; i < dirs.length; i++) {
        names.putIfAbsent(path[t]!.take(i + 1).join('/'), () => dirs[i]);
      }
    }

    final byTmdb = <int, List<Title>>{};
    for (final t in films) {
      if ((t.sagaId ?? 0) > 0 && t.saga != null) (byTmdb[t.sagaId!] ??= []).add(t);
    }
    final loose = <Saga>[];
    for (final e in byTmdb.entries) {
      // Parte da saga em uma pasta e o resto solto, ou no Drive: tudo vai para a
      // pasta. Menos quando ela é uma mistura de filmes, como "Ação".
      final count = <String, int>{};
      for (final t in e.value) {
        if (path[t] case final p?) count[p.join('/')] = (count[p.join('/')] ?? 0) + 1;
      }
      final home = count.keys.where((k) {
        final inside = path.values.where((p) => p.join('/') == k).length;
        return count[k]! * 2 >= inside && (inside > 1 || k.split('/').last == normalize(e.value.first.saga!));
      }).firstOrNull;
      if (home == null) {
        if (e.value.length > 1) loose.add(Saga('g${e.key}', e.value.first.saga!, _sorted(e.value)));
      } else {
        for (final t in e.value) {
          path.putIfAbsent(t, () => home.split('/'));
        }
      }
    }

    List<Saga> level(List<Title> inside, int depth) {
      final by = <String, List<Title>>{};
      for (final t in inside) {
        if (path[t]!.length > depth) (by[path[t]!.take(depth + 1).join('/')] ??= []).add(t);
      }
      return _byName([
        for (final e in by.entries)
          if (e.value.length > 1) Saga('p${e.key}', names[e.key]!, _sorted(e.value), _split(e.value, level(e.value, depth + 1)))
      ]);
    }

    return _byName([...loose, ...level([for (final t in films) if (path.containsKey(t)) t], 0)]);
  }

  /// Uma pasta que só tem outra dentro não ganha mais um nível para abrir.
  static List<Saga> _split(List<Title> all, List<Saga> parts) =>
      parts.length == 1 && parts.single.films.length == all.length ? parts.single.parts : parts;

  static List<Title> _sorted(List<Title> l) {
    String when(Title t) => t.date.isNotEmpty ? t.date : '${t.year ?? 9999}';
    return l..sort((a, b) => when(a) != when(b) ? when(a).compareTo(when(b)) : a.name.compareTo(b.name));
  }

  static List<Saga> _byName(List<Saga> l) => l..sort((a, b) => normalize(a.name).compareTo(normalize(b.name)));

  static Saga? find(List<Saga> all, String id) {
    for (final s in all) {
      final f = s.id == id ? s : find(s.parts, id);
      if (f != null) return f;
    }
    return null;
  }

  /// A coleção mais específica em que o filme está.
  static Saga? having(List<Saga> all, Title t) {
    final s = all.where((s) => s.films.contains(t)).firstOrNull;
    return s == null ? null : having(s.parts, t) ?? s;
  }
}

/// As imagens do TMDB vêm só com o caminho; as de shows, com o endereço inteiro.
String? imageUrl(String? path, String size) => path == null || path.startsWith('http') ? path : '${Endpoints.images}/t/p/$size$path';

class Profile {
  final String id;
  final String name;
  final int color;
  final bool kids;
  const Profile(this.id, this.name, this.color, this.kids);
  factory Profile.fromMap(String id, Map m) => Profile(
      id, m['name'] as String? ?? 'Perfil', (m['color'] as num?)?.toInt() ?? 0, m['kids'] == true);
  Map<String, dynamic> toMap() => {'name': name, 'color': color, 'kids': kids};
}

class Progress {
  final int pos, dur, at; // segundos, segundos, ms
  const Progress(this.pos, this.dur, this.at);
  factory Progress.fromMap(Map m) =>
      Progress((m['p'] as num).toInt(), (m['d'] as num).toInt(), (m['t'] as num?)?.toInt() ?? 0);
  Map<String, dynamic> toMap() => {'p': pos, 'd': dur, 't': at};
  double get fraction => dur <= 0 ? 0 : (pos / dur).clamp(0, 1).toDouble();
  bool get done => dur > 0 && fraction >= 0.93;
  bool get started => pos > 15;
}

/// O que um perfil sabe sobre um título.
class TitleState {
  bool favorite;
  int like; // -1, 0, 1
  Map<String, Progress> progress; // "m" para filme, "s1e2" para episódio
  TitleState({this.favorite = false, this.like = 0, Map<String, Progress>? progress}) : progress = progress ?? {};
  factory TitleState.fromMap(Map m) =>
      TitleState(favorite: m['fav'] == true, like: (m['like'] as num?)?.toInt() ?? 0, progress: {
        for (final e in (m['p'] as Map? ?? const {}).entries) e.key as String: Progress.fromMap(e.value as Map)
      });
  Map<String, dynamic> toMap() =>
      {'fav': favorite, 'like': like, 'p': {for (final e in progress.entries) e.key: e.value.toMap()}};
  int get lastWatched => progress.values.fold(0, (a, b) => b.at > a ? b.at : a);
}

class UserList {
  final String id;
  String name;
  List<String> items;
  UserList(this.id, this.name, this.items);
}
