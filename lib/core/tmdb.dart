import 'dart:convert';

import 'package:http/http.dart' as http;

import 'config.dart';
import 'firebase.dart' show ApiException;
import 'models.dart';
import 'parser.dart';

/// Um resultado da pesquisa manual.
class TmdbHit {
  final bool isSeries;
  final int tmdbId;
  final String name, originalName, overview;
  final int? year;
  final String? poster;
  final double popularity;
  TmdbHit(this.isSeries, Map m)
      : tmdbId = m['id'] as int,
        name = '${m['title'] ?? m['name'] ?? ''}',
        originalName = '${m['original_title'] ?? m['original_name'] ?? ''}',
        overview = '${m['overview'] ?? ''}',
        year = int.tryParse('${m['release_date'] ?? m['first_air_date'] ?? ''}'.split('-').first),
        poster = m['poster_path'] as String?,
        popularity = (m['popularity'] as num?)?.toDouble() ?? 0;

  /// O mesmo código usado no catálogo.
  String get id => '${isSeries ? 't' : 'm'}$tmdbId';
}

/// Capas, descrições, temporadas e o código do IMDb, vindos do TMDB.
class Tmdb {
  final String key;
  final http.Client client;
  Tmdb(this.key, this.client);

  Future<Map<String, dynamic>> _get(String path, [Map<String, String> q = const {}]) async {
    final bearer = key.length > 40; // token v4; a chave v3 tem 32 letras
    final uri = Uri.parse('${Endpoints.tmdb}/3/$path')
        .replace(queryParameters: {'language': 'pt-BR', ...q, if (!bearer) 'api_key': key});
    for (var attempt = 0;; attempt++) {
      final r = await client
          .get(uri, headers: {if (bearer) 'authorization': 'Bearer $key'}).timeout(const Duration(seconds: 20));
      if (r.statusCode == 200) return jsonDecode(utf8.decode(r.bodyBytes)) as Map<String, dynamic>;
      if ((r.statusCode == 429 || r.statusCode >= 500) && attempt < 3) {
        await Future.delayed(Duration(seconds: 1 << attempt));
        continue;
      }
      throw ApiException(r.statusCode, 'TMDB respondeu ${r.statusCode}');
    }
  }

  Future<void> check() => _get('configuration');

  /// Encontra o título. Devolve (é série, id no TMDB) ou nulo.
  Future<(bool, int)?> match(ParsedFile p) async {
    if (p.imdbId != null) {
      final byId = await findImdb(p.imdbId!);
      if (byId != null) return byId;
    }
    final kind = p.isEpisode ? 'tv' : 'movie';
    final yearKey = p.isEpisode ? 'first_air_date_year' : 'year';
    var results = (await _get('search/$kind', {'query': p.title, if (p.year != null) yearKey: '${p.year}'}))['results'] as List;
    if (results.isEmpty && p.year != null) results = (await _get('search/$kind', {'query': p.title}))['results'] as List;
    var id = pick(results, p);
    // "Velozes e Furiosos 1": o primeiro filme quase nunca tem o número no nome.
    final first = RegExp(r'^(.+?)\s+(?:1|I)$').firstMatch(p.title)?.group(1);
    if (id == null && first != null && !p.isEpisode) {
      final q = ParsedFile(first, year: p.year);
      id = pick((await _get('search/$kind', {'query': first, if (p.year != null) yearKey: '${p.year}'}))['results'] as List, q, exact: true);
    }
    return id == null ? null : (p.isEpisode, id);
  }

  Future<(bool, int)?> findImdb(String imdb) async {
    final m = await _get('find/$imdb', {'external_source': 'imdb_id'});
    final mv = m['movie_results'] as List, tv = m['tv_results'] as List;
    if (mv.isNotEmpty) return (false, mv.first['id'] as int);
    if (tv.isNotEmpty) return (true, tv.first['id'] as int);
    return null;
  }

  /// Escolha manual gravada: o código do IMDb ou o próprio título ("m603", "t1399").
  Future<(bool, int)?> resolve(String chosen) async =>
      isTitleId(chosen) ? (chosen.startsWith('t'), int.parse(chosen.substring(1))) : await findImdb(chosen);

  static bool isTitleId(String s) => RegExp(r'^[mt]\d+$').hasMatch(s);

  /// Pesquisa manual por nome ou pelo link do IMDb, em filmes e séries.
  Future<List<TmdbHit>> search(String text) async {
    final imdb = RegExp(r'tt\d{7,9}').stringMatch(text);
    if (imdb != null) {
      final m = await _get('find/$imdb', {'external_source': 'imdb_id'});
      return [
        for (final r in m['movie_results'] as List) TmdbHit(false, r as Map),
        for (final r in m['tv_results'] as List) TmdbHit(true, r as Map),
      ];
    }
    Future<List<TmdbHit>> run(String q) async {
      final (mv, tv) = await (_get('search/movie', {'query': q}), _get('search/tv', {'query': q})).wait;
      final hits = [
        for (final r in (mv['results'] as List).take(12)) TmdbHit(false, r as Map),
        for (final r in (tv['results'] as List).take(12)) TmdbHit(true, r as Map),
      ];
      final want = normalize(q);
      double rank(TmdbHit h) => [h.name, h.originalName].map((n) => similarity(want, normalize(n))).reduce((a, b) => a > b ? a : b);
      return hits..sort((a, b) {
          final c = rank(b).compareTo(rank(a));
          return c != 0 ? c : b.popularity.compareTo(a.popularity);
        });
    }

    final q = text.trim();
    if (q.isEmpty) return [];
    final hits = await run(q);
    // "Nome 2019" não acha nada no TMDB; tenta de novo sem o ano.
    final noYear = q.replaceFirst(RegExp(r'\s+\(?(19|20)\d\d\)?$'), '');
    return hits.isEmpty && noYear != q ? run(noYear) : hits;
  }

  static int? pick(List results, ParsedFile p, {bool exact = false}) {
    final want = normalize(p.title);
    int? best;
    var bestScore = 0.0;
    for (var i = 0; i < results.length && i < 10; i++) {
      final r = results[i] as Map;
      var name = 0.0;
      for (final f in ['title', 'original_title', 'name', 'original_name']) {
        if (r[f] != null) {
          final full = '${r[f]}';
          var s = similarity(want, normalize(full));
          // "Premonição 6" é "Premonição 6: Laços de Sangue".
          final cut = full.indexOf(RegExp(r':|\s[-–]\s'));
          if (cut > 0 && !exact && normalize(full.substring(0, cut)) == want && s < 0.9) s = 0.9;
          if (exact && s < 1) s = 0;
          if (s > name) name = s;
        }
      }
      final date = '${r['release_date'] ?? r['first_air_date'] ?? ''}';
      final y = date.length >= 4 ? int.tryParse(date.substring(0, 4)) : null;
      var score = name - i * 0.01;
      if (p.year != null && y != null) score += (y - p.year!).abs() <= 1 ? 0.35 : -0.4;
      if (score > bestScore) {
        bestScore = score;
        best = r['id'] as int;
      }
    }
    // Muitos shows não estão no TMDB: só vale um nome quase igual.
    return bestScore >= (p.category == 'Shows' ? 0.85 : 0.6) ? best : null;
  }

  static double similarity(String a, String b) {
    if (a == b) return 1;
    final x = a.split(' ').toSet(), y = b.split(' ').toSet();
    return 0.95 * 2 * x.intersection(y).length / (x.length + y.length);
  }

  /// Preenche o título com os dados do TMDB, sem mexer nos arquivos.
  Future<void> fill(Title t) async {
    final path = '${t.isSeries ? 'tv' : 'movie'}/${t.tmdbId}';
    final m = await _get(path, {'append_to_response': 'external_ids,credits,${t.isSeries ? 'content_ratings' : 'release_dates'}'});
    t.name = (m['title'] ?? m['name'] ?? t.name) as String;
    t.originalName = (m['original_title'] ?? m['original_name'] ?? '') as String;
    t.overview = m['overview'] as String? ?? '';
    if (t.overview.isEmpty) t.overview = (await _get(path, {'language': 'en-US'}))['overview'] as String? ?? '';
    final date = '${m['release_date'] ?? m['first_air_date'] ?? ''}';
    t.date = date;
    t.year = date.length >= 4 ? int.tryParse(date.substring(0, 4)) : t.year;
    t.rated = _brazil(m);
    final saga = m['belongs_to_collection'] as Map?;
    t.sagaId = (saga?['id'] as num?)?.toInt() ?? 0;
    t.saga = saga == null ? null : sagaName('${saga['name']}');
    t.sagaPoster = saga?['poster_path'] as String?;
    t.imdbId = (m['imdb_id'] ?? (m['external_ids'] as Map?)?['imdb_id']) as String?;
    t.poster = m['poster_path'] as String?;
    t.backdrop = m['backdrop_path'] as String?;
    // Filmes e séries usam nomes diferentes para alguns gêneros; aqui viram um só.
    t.genres = {
      for (final g in m['genres'] as List? ?? const [])
        for (final n in '${g['name']}'.split(' & '))
          const {'Action': 'Ação', 'Adventure': 'Aventura', 'Sci-Fi': 'Ficção científica', 'Fantasy': 'Fantasia', 'War': 'Guerra', 'Politics': 'Política'}[n] ?? n
    }.toList();
    t.cast = [for (final c in ((m['credits'] as Map?)?['cast'] as List? ?? const []).take(6)) '${c['name']}'];
    t.rating = double.parse(((m['vote_average'] as num?) ?? 0).toStringAsFixed(1));
    t.runtime = (m['runtime'] as num?)?.toInt() ?? 0;
    t.metaAt = DateTime.now().millisecondsSinceEpoch;
  }

  /// Classificação indicativa do Brasil; vazia se o TMDB não tiver.
  static String _brazil(Map m) {
    final all = ((m['content_ratings'] ?? m['release_dates']) as Map?)?['results'] as List? ?? const [];
    final br = all.where((r) => r['iso_3166_1'] == 'BR').firstOrNull as Map?;
    final found = [
      if (br?['rating'] != null) '${br!['rating']}',
      for (final d in br?['release_dates'] as List? ?? const []) '${d['certification'] ?? ''}',
    ];
    // "A14" é a autoclassificação, com a mesma idade.
    return found.map((s) => RegExp(r'^A?(L|6|10|12|14|16|18)$').firstMatch(s.trim())?.group(1)).nonNulls.firstOrNull ?? '';
  }

  /// "Velozes e Furiosos - Coleção" vira "Velozes e Furiosos".
  static String sagaName(String s) {
    final n = s
        .replaceAll(RegExp(r'[\s\-–:]*[(\[]?(cole[cç][aã]o|collection)[)\]]?\s*$', caseSensitive: false), '')
        .replaceFirst(RegExp(r'^cole[cç][aã]o\s+(d[aoe]s?\s+)?', caseSensitive: false), '')
        .trim();
    return n.isEmpty ? s : n;
  }

  Future<Map<int, Episode>> season(int tvId, int season) async {
    try {
      final m = await _get('tv/$tvId/season/$season');
      return {
        for (final e in m['episodes'] as List)
          (e['episode_number'] as num).toInt(): Episode(season, (e['episode_number'] as num).toInt(),
              name: e['name'] as String? ?? '',
              overview: _short(e['overview'] as String? ?? ''),
              still: e['still_path'] as String?,
              airDate: e['air_date'] as String?,
              runtime: (e['runtime'] as num?)?.toInt() ?? 0)
      };
    } on ApiException catch (e) {
      if (e.notFound) return {};
      rethrow;
    }
  }

  static String _short(String s) => s.length <= 320 ? s : '${s.substring(0, 317)}…';
}
