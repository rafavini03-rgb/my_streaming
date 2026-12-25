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
  const FileRef(this.scope, this.id, this.name, this.size, [this.subs = const [], this.measured = 0, this.tags]);

  factory FileRef.fromMap(Map m) => FileRef(m['k'] as String, m['id'] as String, m['n'] as String,
      (m['z'] as num?)?.toInt() ?? 0, [for (final s in m['subs'] as List? ?? const []) SubRef.fromMap(s as Map)],
      (m['q'] as num?)?.toInt() ?? 0, m['v'] as String?);
  Map<String, dynamic> toMap() =>
      {'k': scope, 'id': id, 'n': name, 'z': size, if (measured > 0) 'q': measured, 'v': ?tags, if (subs.isNotEmpty) 'subs': [for (final s in subs) s.toMap()]};

  bool get isDrive => scope == 'drive';
  String get ext => name.contains('.') ? name.split('.').last.toLowerCase() : '';
  @override
  bool operator ==(Object other) => other is FileRef && other.scope == scope && other.id == id;
  @override
  int get hashCode => Object.hash(scope, id);

  FileRef withQuality(int q) => FileRef(scope, id, name, size, subs, q, tags);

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
  List<FileRef> files;
  Episode(this.s, this.e,
      {this.name = '', this.overview = '', this.still, this.airDate, this.runtime = 0, this.files = const []});

  static String keyOf(int s, int e) => 's${s}e$e';
  String get key => keyOf(s, e);
  String get title => name.isEmpty ? 'Episódio $e' : name;

  factory Episode.fromMap(Map m) => Episode((m['s'] as num).toInt(), (m['e'] as num).toInt(),
      name: m['n'] as String? ?? '',
      overview: m['o'] as String? ?? '',
      still: m['i'] as String?,
      airDate: m['d'] as String?,
      runtime: (m['r'] as num?)?.toInt() ?? 0,
      files: [for (final f in m['f'] as List? ?? const []) FileRef.fromMap(f as Map)]);
  Map<String, dynamic> toMap() => {
        's': s, 'e': e, 'n': name, 'o': overview, 'i': still, 'd': airDate, 'r': runtime,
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
      {this.name = '', this.originalName = '', this.overview = '', this.year, this.tmdbId, this.imdbId, this.poster, this.sagaId, this.saga, this.sagaPoster, this.date = '',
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
        'sg': sagaId, 'sgn': saga, 'sgp': sagaPoster, 'date': date,
        'files': [for (final f in files) f.toMap()],
        'eps': [for (final e in episodes) e.toMap()],
      };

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

/// Filmes da mesma coleção, na ordem de lançamento.
class Saga {
  final int id;
  final List<Title> films;
  Saga(this.id, this.films);
  String get name => films.first.saga!;
  String? get poster => films.map((t) => t.sagaPoster).nonNulls.firstOrNull ?? films.first.poster;

  /// Agrupa os filmes; um filme sozinho ainda não forma uma saga.
  static List<Saga> of(Iterable<Title> titles) {
    final by = <int, List<Title>>{};
    for (final t in titles) {
      if (!t.isSeries && (t.sagaId ?? 0) > 0 && t.saga != null) (by[t.sagaId!] ??= []).add(t);
    }
    String when(Title t) => t.date.isNotEmpty ? t.date : '${t.year ?? 9999}';
    return [
      for (final e in by.entries)
        if (e.value.length > 1) Saga(e.key, e.value..sort((a, b) => when(a) != when(b) ? when(a).compareTo(when(b)) : a.name.compareTo(b.name)))
    ]..sort((a, b) => normalize(a.name).compareTo(normalize(b.name)));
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
