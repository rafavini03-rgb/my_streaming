/// Descobre, pelo nome do arquivo e das pastas, qual é o filme ou o episódio.
class ParsedFile {
  final String title;
  final int? year, season, episode;
  final int? lastEpisode; // arquivo com mais de um episódio: S01E01-E02
  final String? imdbId;
  final String? category;
  final String? age; // classificação escrita entre chaves: "L", "6"… "18"
  final String? folder; // coleção dentro de Filmes: "Marvel/Homem Aranha"
  final String? extra; // o que vem depois da resolução: "IMAX"
  const ParsedFile(this.title, {this.year, this.season, this.episode, this.lastEpisode, this.imdbId, this.category, this.age, this.folder, this.extra});
  bool get isEpisode => episode != null;
  String get key => imdbId ?? '${isEpisode ? 'tv' : 'mv'}:${normalize(title)}${isEpisode ? '' : ':${year ?? ''}'}';
  @override
  String toString() => '$title|$year|s$season e$episode|$imdbId|$category';
}

const videoExts = {'mkv', 'mp4', 'm4v', 'avi', 'mov', 'webm', 'ts', 'm2ts', 'wmv', 'mpg', 'mpeg', 'flv', 'ogv'};
const subExts = {'srt', 'vtt', 'ass', 'ssa'};

/// Pastas que marcam o que está dentro como infantil, em qualquer nível.
const kidsFolders = {'infantil', 'infantis', 'kids', 'criancas', 'desenhos', 'desenhos infantis', 'filmes infantis', 'series infantis'};

/// Pastas de shows de música, em qualquer nível.
const showFolders = {'show', 'shows', 'shows musicais', 'shows de musica', 'shows ao vivo', 'musica ao vivo', 'concertos', 'dvds de shows'};

/// Pastas em que tudo é filme, e cada subpasta é uma coleção.
const filmFolders = {'filme', 'filmes', 'movie', 'movies'};

const _from = 'àáâãäåçèéêëìíîïñòóôõöùúûüýÿ';
const _to = 'aaaaaaceeeeiiiinooooouuuuyy';

String normalize(String s) {
  final b = StringBuffer();
  for (final c in s.toLowerCase().split('')) {
    final i = _from.indexOf(c);
    b.write(i < 0 ? c : _to[i]);
  }
  return b.toString().replaceAll('&', ' e ').replaceAll(RegExp(r"['’`]"), '').replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), ' ').trim();
}

const _generic = {
  'filme', 'filmes', 'movie', 'movies', 'serie', 'series', 'tv', 'tv shows', 'shows', 'video', 'videos', 'downloads',
  'download', 'midia', 'media', 'novos', 'torrents', 'meu streaming', 'streaming', 'outros', 'legendas',
};
final _imdb = RegExp(r'tt\d{7,9}');
final _seasonDir = RegExp(r'^(?:.*\b)?(?:season|temporada|temp|staffel|s|t)\s*0*(\d{1,2})\b|^0*(\d{1,2})\s*[ªaº°]?\s*(?:temporada|season)\b',
    caseSensitive: false);
final _specials = RegExp(r'^(specials?|especiais|extras tv)$', caseSensitive: false);
final _se = RegExp(r'\b[st]\s?(\d{1,2})\s?[\s._-]?\s?(?:e|ep)\s?(\d{1,4})(?:\D|$)', caseSensitive: false);
final _nx = RegExp(r'(?:^|\D)(\d{1,2})x(\d{2,3})(?:\D|$)', caseSensitive: false);
final _long = RegExp(r'(?:temporada|season)\s*(\d{1,2}).{0,5}?(?:epis[oó]dio|episode|ep)\s*(\d{1,4})', caseSensitive: false);
final _ep = RegExp(r'(?:^|[^\p{L}])(?:epis[oó]dio|episode|cap[ií]tulo|ep|e)\s*\.?\s*(\d{1,4})(?:\D|$)',
    caseSensitive: false, unicode: true);
final _lead = RegExp(r'^\s*(\d{1,4})(?:\D|$)');
final _dash = RegExp(r'\s-\s(\d{1,4})(?:\s|$|v\d)');
final _tags = RegExp(
    r'\b(4320p|2160p|1440p|1080p|1080i|720p|576p|480p|360p|8k|4k|uhd|ultra ?hd|full ?hd|fhd|hdr10?|dolby ?vision|imax|open ?matte|vers[aã]o (?:imax|estendida|do diretor)|director.?s cut|remasterizad[ao]|sem cortes|dual ?[aá]udio|blu-?ray|b[rd]rip|web-?dl|webrip|web|hdtv|hdrip|dvdrip|dvd|cam|x26[45]|h ?26[45]|hevc|avc|xvid|aac|ac3|eac3|dts|ddp?5?|atmos|truehd|dual|dublado|legendado|leg|dub|nacional|remux|remastered|extended|proper|repack|unrated|multi|10bit|complete|completa)\b',
    caseSensitive: false);

final _leading = RegExp(r'^(?:[\s\-–(\[]*\b(?:2160p|1080p|720p|480p|8k|4k|uhd|full ?hd|imax)\b[\s\-–)\]]*)+', caseSensitive: false);

// Nomes no padrão "Título (Ano) 1080p IMAX {14}" e "Série S01E02 - Título 720p".
// Neles o título é exatamente o que está escrito, mesmo com palavras como "Web".
final _film = RegExp(r'^(.+) \((\d{4})\) \d{3,4}p(?: ([^{}]+?))?(?: \{(?:L|6|10|12|14|16|18)\})?$');
final _age = RegExp(r'\{\s*(L|6|10|12|14|16|18)\s*\}', caseSensitive: false);
final _until = RegExp(r'^\s?-?\s?(?:e|ep)\s?(\d{1,4})(?:\D|$)', caseSensitive: false);

String _spaces(String s) => s.replaceAll(RegExp(r'[._]+'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();

(String, int?) cleanTitle(String raw) {
  var s = _spaces(raw.replaceAll(_imdb, ' '));
  int? year;
  // O último ano com texto antes dele é o de lançamento ("Blade Runner 2049 2017").
  final years = RegExp(r'(?:^|[\s(\[])((?:19|20)\d{2})(?=$|[\s)\]])').allMatches(s).toList();
  for (final m in years.reversed) {
    final y = int.parse(m.group(1)!);
    if (y > DateTime.now().year + 2) continue;
    if (normalize(s.substring(0, m.start)).isEmpty) continue;
    year = y;
    s = s.substring(0, m.start);
    break;
  }
  s = s.replaceAll(RegExp(r'\[[^\]]*\]|\{[^}]*\}'), ' ');
  // "4K - Filme" e "IMAX Filme": o que vem antes do nome não faz parte dele.
  s = s.replaceFirst(_leading, '');
  final t = _tags.firstMatch(s);
  if (t != null && t.start > 0) s = s.substring(0, t.start);
  s = s.replaceAll(RegExp(r'\(\s*\)'), ' ').replaceAll(RegExp(r'\s+'), ' ');
  s = s.replaceAll(RegExp(r'^[\s\-–(\[]+|[\s\-–(\[]+$'), '');
  return (s, year);
}

/// Nome de um show. O ano e palavras como "DVD" podem estar no meio e fazem
/// diferença: "Rock in Rio 2019 - Iron Maiden".
(String, int?) cleanShow(String raw) {
  var s = _spaces(raw.replaceAll(_imdb, ' ')).replaceAll(RegExp(r'\[[^\]]*\]|\{[^}]*\}'), ' ');
  final t = RegExp(r'\b(4320p|2160p|1440p|1080[pi]|720p|576p|480p|360p|blu-?ray|b[rd]rip|web-?dl|webrip|hdtv|dvdrip|x26[45]|h ?26[45]|hevc|aac|ac3|dts)\b', caseSensitive: false).firstMatch(s);
  if (t != null && t.start > 0) s = s.substring(0, t.start);
  s = s.replaceAll(RegExp(r'\b(8k|4k|uhd|ultra ?hd|full ?hd|fhd|hdr10?)\b', caseSensitive: false), ' ');
  s = _spaces(s.replaceAll(RegExp(r'\(\s*\)'), ' ')).replaceAll(RegExp(r'^[\s\-–(\[]+|[\s\-–(\[]+$'), '');
  final y = RegExp(r'^(.+?)[\s\-–(]+((?:19|20)\d{2})\)?$').firstMatch(s);
  return y == null ? (s, null) : (y.group(1)!, int.parse(y.group(2)!));
}

bool isGeneric(String dir) => _generic.contains(normalize(dir));

/// [path]: caminho a partir da pasta escolhida, com "/" como separador.
ParsedFile? parsePath(String path) {
  final parts = path.split('/').where((p) => p.isNotEmpty).toList();
  final file = parts.removeLast();
  final dot = file.lastIndexOf('.');
  final base = dot > 0 ? file.substring(0, dot) : file;
  if (RegExp(r'(^|[\W_])(sample|trailer)([\W_]|$)', caseSensitive: false).hasMatch(base) && base.length < 60 && !RegExp(r'\d{4}').hasMatch(base)) {
    return null;
  }

  final folderAge = parts.reversed.map(_age.firstMatch).nonNulls.firstOrNull;
  final age = (_age.firstMatch(base) ?? folderAge)?.group(1)!.toUpperCase();
  final typeDir = parts.lastIndexWhere((d) => filmFolders.contains(normalize(d)));

  String? imdb = _imdb.stringMatch(base);
  for (final d in parts.reversed) {
    imdb ??= _imdb.stringMatch(d);
  }

  final name = _spaces(base.replaceAll(_imdb, ' '));
  int? dirSeason;
  var seriesDir = parts.length - 1;
  if (parts.isNotEmpty) {
    final d = _spaces(parts.last);
    final m = _seasonDir.firstMatch(d);
    if (m != null) {
      dirSeason = int.parse(m.group(1) ?? m.group(2)!);
      seriesDir--;
    } else if (_specials.hasMatch(d)) {
      dirSeason = 0;
      seriesDir--;
    }
  }

  // Dentro de Filmes, "Star Wars Episódio 4" é um filme.
  final inFilms = typeDir >= 0 && dirSeason == null;
  int? season, episode, last;
  var before = '';
  final show = parts.any((d) => showFolders.contains(normalize(d)));
  final m = _se.firstMatch(name) ?? (inFilms ? null : _long.firstMatch(name) ?? (show ? null : _nx.firstMatch(name)));
  if (m != null) {
    season = int.parse(m.group(1)!);
    episode = int.parse(m.group(2)!);
    before = name.substring(0, m.start);
    final digits = m.start + m.group(0)!.lastIndexOf(m.group(2)!) + m.group(2)!.length;
    final to = int.tryParse(_until.firstMatch(name.substring(digits))?.group(1) ?? '') ?? 0;
    if (to > episode && to - episode < 10) last = to;
  } else {
    final x = (show || inFilms) && dirSeason == null ? null : _ep.firstMatch(name) ?? (dirSeason != null ? _lead.firstMatch(name) ?? _dash.firstMatch(name) : null);
    if (x != null) {
      season = dirSeason ?? 1;
      episode = int.parse(x.group(1)!);
      before = name.substring(0, x.start);
    }
  }

  String? titleDir(int i) => i >= 0 && !isGeneric(parts[i]) ? parts[i] : null;
  final kids = parts.where((d) => kidsFolders.contains(normalize(d))).firstOrNull;
  final category = kids != null
      ? 'Infantil'
      : show && episode == null
      ? 'Shows'
      : parts.length > 1 && !isGeneric(parts.first) ||
          parts.length == 1 && dirSeason == null && !isGeneric(parts.first)
      ? _spaces(parts.first)
      : null;

  if (episode != null) {
    var (t, y) = cleanTitle(before);
    if (dirSeason != null) {
      final d = titleDir(seriesDir);
      if (d != null) {
        final c = cleanTitle(d);
        if (c.$1.isNotEmpty) (t, y) = c;
      } else if (t.isEmpty) {
        // "Dark Temporada 1/01.mkv"
        t = cleanTitle(_spaces(parts.last).replaceAll(RegExp(r'(season|temporada|temp|\bs|\bt)\s*\d+.*', caseSensitive: false), '')).$1;
      }
    }
    if (t.isEmpty) {
      final d = titleDir(parts.length - 1);
      if (d != null) (t, y) = cleanTitle(d);
    }
    if (t.isEmpty) t = cleanTitle(base).$1;
    return ParsedFile(t, year: y, season: season, episode: episode, lastEpisode: last, imdbId: imdb, category: category, age: age);
  }

  if (category == 'Shows') {
    final (t, y) = cleanShow(base);
    return ParsedFile(t.isEmpty ? name : t, year: y, imdbId: imdb, category: category, age: age);
  }

  final exact = _film.firstMatch(base.trim());
  var (t, y) = exact == null ? cleanTitle(base) : (exact.group(1)!.trim(), int.parse(exact.group(2)!));
  if (y == null && parts.isNotEmpty) {
    final c = cleanTitle(parts.last);
    if (c.$2 != null && c.$1.isNotEmpty) (t, y) = c;
  }
  // "Premonição 6/IMAX 4K.mkv": o nome está na pasta.
  if (t.isEmpty && titleDir(parts.length - 1) != null) (t, y) = cleanTitle(parts.last);
  if (t.isEmpty) t = name;
  final folder = typeDir < 0 ? '' : [for (final d in parts.skip(typeDir + 1)) if (_isCollection(d)) d.replaceAll(_age, '').trim()].join('/');
  return ParsedFile(t, year: y, imdbId: imdb, category: category, age: age, folder: folder.isEmpty ? null : folder, extra: exact?.group(3));
}

/// "Rocky" e "Marvel" são coleções. "4K", "Novos", "Infantil" e a pasta de um
/// filme só, "A Origem (2010)", não são.
bool _isCollection(String dir) {
  if (isGeneric(dir) || kidsFolders.contains(normalize(dir)) || showFolders.contains(normalize(dir))) return false;
  final (t, y) = cleanTitle(dir);
  return y == null && normalize(t).isNotEmpty && _tags.matchAsPrefix(t)?.end != t.length && !_imdb.hasMatch(dir);
}

/// Idioma de uma legenda pelo final do nome: "Filme.pt-BR.srt" → "pt-br".
String subtitleLang(String name, String videoBase) {
  final base = name.contains('.') ? name.substring(0, name.lastIndexOf('.')) : name;
  if (base.length <= videoBase.length) return '';
  return base.substring(videoBase.length).replaceAll(RegExp(r'^[\s._\-(\[]+|[\s)\]]+$'), '').toLowerCase();
}
