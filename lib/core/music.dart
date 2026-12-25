import 'dart:convert';

import 'package:http/http.dart' as http;

import 'config.dart';
import 'firebase.dart' show ApiException;
import 'models.dart';
import 'parser.dart' show normalize;

/// Uma imagem que pode virar a capa de um show.
class ShowArt {
  final String name, kind, image;
  final String? wide; // para o topo da página
  final String overview;
  const ShowArt(this.name, this.kind, this.image, {this.wide, this.overview = ''});
}

/// Foto e descrição de artistas, para os shows que o TMDB não conhece.
/// TheAudioDB tem biografia em português; o Deezer conhece mais artistas do
/// Brasil. Os dois são abertos, sem conta.
class MusicCatalog {
  final http.Client client;
  MusicCatalog(this.client);
  final _seen = <String, ShowArt?>{};

  Future<Map> _get(String url, Map<String, String> q) async {
    final r = await client.get(Uri.parse(url).replace(queryParameters: q)).timeout(const Duration(seconds: 15));
    if (r.statusCode != 200) throw ApiException(r.statusCode, 'O catálogo de música respondeu ${r.statusCode}');
    final m = jsonDecode(utf8.decode(r.bodyBytes)) as Map;
    if (m['error'] != null) throw ApiException(503, 'O catálogo de música está ocupado'); // o Deezer avisa com 200
    return m;
  }

  Future<List<Map>> _audioDb(String name) async =>
      [for (final a in (await _get('${Endpoints.audioDb}/api/v1/json/123/search.php', {'s': name}))['artists'] as List? ?? const []) a as Map];

  Future<List<Map>> _deezer(String what, String text) async =>
      [for (final a in (await _get('${Endpoints.deezer}/search/$what', {'q': text, 'limit': '12'}))['data'] as List? ?? const []) a as Map];

  static String? _url(dynamic u) => u is String && u.startsWith('http') && !RegExp(r'/images/\w+//').hasMatch(u) ? u : null;

  static final _live = RegExp(
      r'[\s,(\[]+(ao vivo|live|ac[uú]stico|unplugged|dvd|in concert|concert|concerto|show|tour|turn[eê]|mtv|na|no|em|at|from|the)\b.*$',
      caseSensitive: false);
  static final _event = RegExp(r'\b(rock in rio|lollapalooza|the town|villa mix|planeta atlantida|festival|glastonbury|coachella|tomorrowland|woodstock|show|shows|ao vivo|live|dvd|tour|turne|mtv)\b');

  /// Quem pode ser o artista, pelo nome do show, do mais provável ao menos.
  static List<String> artistsIn(String title) {
    final parts = title.split(RegExp(r'\s+[-–|]\s+|:\s+'));
    final out = <String>{};
    for (final raw in parts) {
      final p = raw.replaceAll(RegExp(r'\(?\b(19|20)\d{2}\b\)?'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
      for (final c in [p, p.replaceFirst(_live, '').trim()]) {
        if (c.length > 1 && !_event.hasMatch(normalize(c))) out.add(c);
      }
    }
    return out.toList();
  }

  /// O artista com exatamente este nome. Um parecido daria a foto errada.
  Future<ShowArt?> artist(String name) async {
    final want = normalize(name);
    if (_seen.containsKey(want)) return _seen[want];
    bool same(dynamic n) => normalize('$n') == want;
    String? image, wide, found;
    var overview = '';
    final a = (await _audioDb(name)).where((a) => same(a['strArtist'])).firstOrNull;
    if (a != null) {
      found = '${a['strArtist']}';
      image = _url(a['strArtistThumb']) ?? _url(a['strArtistFanart']);
      wide = _url(a['strArtistFanart']) ?? _url(a['strArtistWideThumb']);
      overview = short('${a['strBiographyPT'] ?? ''}');
    }
    if (image == null) {
      final d = (await _deezer('artist', name)).where((d) => same(d['name']) && _url(d['picture_xl']) != null).toList()
        ..sort((x, y) => ((y['nb_fan'] as num?) ?? 0).compareTo((x['nb_fan'] as num?) ?? 0));
      if (d.isNotEmpty) {
        found ??= '${d.first['name']}';
        image = _url(d.first['picture_xl']);
      }
    }
    return _seen[want] = image == null ? null : ShowArt(found!, 'Artista', image, wide: wide, overview: overview);
  }

  /// Completa um show sem capa. Falso quando ninguém foi encontrado.
  Future<bool> fill(Title t) async {
    for (final n in artistsIn(t.name)) {
      final a = await artist(n);
      if (a == null) continue;
      apply(t, a);
      t.cast = [a.name];
      return true;
    }
    return false;
  }

  static void apply(Title t, ShowArt a) {
    t
      ..poster = a.image
      ..backdrop = a.wide ?? a.image
      ..genres = t.genres.isEmpty ? ['Música'] : t.genres;
    if (a.overview.isNotEmpty) t.overview = a.overview;
  }

  /// Opções para a troca manual: fotos do artista e capas de discos.
  Future<List<ShowArt>> search(String text) async {
    Object? failed;
    Future<List<Map>> soft(Future<List<Map>> f) => f.catchError((Object e) {
          failed = e;
          return <Map>[];
        });
    final (db, artists, albums) = await (soft(_audioDb(text)), soft(_deezer('artist', text)), soft(_deezer('album', text))).wait;
    final out = <String, ShowArt>{};
    void add(dynamic name, String kind, dynamic image, {dynamic wide, String overview = ''}) {
      final u = _url(image);
      if (u != null) out[u] ??= ShowArt('$name', kind, u, wide: _url(wide), overview: overview);
    }

    for (final a in db) {
      final bio = short('${a['strBiographyPT'] ?? ''}');
      add(a['strArtist'], 'Artista', a['strArtistThumb'], wide: a['strArtistFanart'], overview: bio);
      for (final k in ['strArtistFanart', 'strArtistFanart2', 'strArtistFanart3', 'strArtistFanart4']) {
        add(a['strArtist'], 'Artista', a[k], overview: bio);
      }
    }
    for (final a in artists.take(4)) {
      add(a['name'], 'Artista', a['picture_xl']);
    }
    for (final a in albums) {
      add('${a['title']} · ${(a['artist'] as Map?)?['name'] ?? ''}', 'Disco', a['cover_xl']);
    }
    if (out.isEmpty && failed != null) throw failed!;
    return out.values.toList();
  }

  /// O começo da biografia, até o fim de uma frase.
  static String short(String s, [int max = 600]) {
    final t = s.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (t.length <= max) return t;
    final cut = t.substring(0, max), end = cut.lastIndexOf('. ');
    return end > max ~/ 3 ? cut.substring(0, end + 1) : '${cut.substring(0, cut.lastIndexOf(' '))}…';
  }
}
