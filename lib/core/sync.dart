import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'drive.dart' show ScannedFile;
import 'firebase.dart';
import 'models.dart';
import 'music.dart';
import 'parser.dart';
import 'tmdb.dart';
import 'versions.dart';

class SyncResult {
  int added = 0, updated = 0, removed = 0, failed = 0;
  @override
  String toString() {
    final p = [
      if (added > 0) '$added novos',
      if (updated > 0) '$updated atualizados',
      if (removed > 0) '$removed removidos',
      if (failed > 0) '$failed ficaram para a próxima tentativa',
    ];
    return p.isEmpty ? 'nada mudou' : p.join(', ');
  }
}

class TitleGroup {
  final ParsedFile first;
  final files = <(ParsedFile, FileRef)>[];
  TitleGroup(this.first);
}

/// Compara os arquivos de uma origem com o catálogo e grava só as diferenças.
/// Cada origem ("scope") só mexe nos próprios arquivos, então Drive e HD
/// podem ter o mesmo filme sem um apagar o outro.
class CatalogSync {
  final Firestore db;
  final Tmdb tmdb;
  final void Function(String)? onStatus;

  /// Lê a resolução de um arquivo que a origem não informou.
  final Future<int> Function(String id)? probe;
  CatalogSync(this.db, this.tmdb, {this.onStatus, this.probe});

  static final _unreadable = <String>{}; // não tenta de novo até reiniciar

  late final _music = MusicCatalog(tmdb.client);
  static final _artTried = <String, int>{}; // shows sem artista conhecido; tenta de novo no dia seguinte

  static const _day = 86400000;

  static Map<String, TitleGroup> group(String scope, List<ScannedFile> scanned) {
    String dirOf(String p) => p.contains('/') ? p.substring(0, p.lastIndexOf('/')) : '';
    String baseOf(String p) => p.substring(p.lastIndexOf('/') + 1);
    String extOf(String p) => p.contains('.') ? p.split('.').last.toLowerCase() : '';

    final subs = <String, List<ScannedFile>>{};
    for (final f in scanned) {
      if (subExts.contains(extOf(f.path))) (subs[dirOf(f.path)] ??= []).add(f);
    }
    final groups = <String, TitleGroup>{};
    final sorted = scanned.where((f) => videoExts.contains(extOf(f.path))).toList()
      ..sort((a, b) => a.path.compareTo(b.path));
    for (final f in sorted) {
      final p = parsePath(f.path);
      if (p == null) continue;
      final name = baseOf(f.path);
      final stem = name.substring(0, name.lastIndexOf('.'));
      final ref = FileRef(scope, f.id, name, f.size, [
        for (final s in subs[dirOf(f.path)] ?? const <ScannedFile>[])
          if (baseOf(s.path).toLowerCase().startsWith(stem.toLowerCase()))
            SubRef(s.id, baseOf(s.path), subtitleLang(baseOf(s.path), stem))
      ], f.quality, _edition('${baseOf(dirOf(f.path))} $name', p.extra), p.age, p.folder);
      (groups[p.key] ??= TitleGroup(p)).files.add((p, ref));
    }
    return groups;
  }

  /// Um extra que o app não conhece, "1080p Ultimate Cut", aparece como foi escrito.
  static String _edition(String name, String? extra) {
    final known = editionIn(name);
    return extra == null || editionIn(extra).isNotEmpty ? known : [if (known.isNotEmpty) known, extra].join(' · ');
  }

  /// Pastas de primeiro nível com dois ou mais títulos viram catálogos. A
  /// infantil e a de shows valem com um só, porque têm uma aba própria.
  static Set<String> categories(Iterable<TitleGroup> groups) {
    final count = <String, int>{};
    for (final g in groups) {
      for (final c in {for (final (p, _) in g.files) ?p.category}) {
        count[c] = (count[c] ?? 0) + 1;
      }
    }
    return {for (final e in count.entries) if (e.value > 1 || e.key == 'Infantil' || e.key == 'Shows') e.key};
  }

  Future<SyncResult> run(String scope, List<ScannedFile> scanned, Map<String, Title> catalog,
      Map<String, String> overrides) async {
    final result = SyncResult();
    final groups = group(scope, scanned);
    final before = {for (final t in catalog.values) if (!t.deleted) for (final f in t.allFiles) if (f.scope == scope) f.id: (t, f)};
    await _measure(groups.values, before);
    final cats = categories(groups.values);
    final now = DateTime.now().millisecondsSinceEpoch;
    final byKey = {for (final t in catalog.values) if (!t.deleted) for (final k in t.keys) k: t.id};

    // Vários grupos podem ser o mesmo título (nome em português e em inglês).
    final work = <String, List<TitleGroup>>{};
    final failedKeys = <String>{};
    final isSeries = <String, bool>{};
    var n = 0;
    for (final e in groups.entries) {
      n++;
      final g = e.value;
      final forced = overrides[e.key];
      final knownId = byKey[e.key];
      // Arquivo que já estava em um título, mas cujo nome agora é lido de outro
      // jeito: a identificação antiga, talvez feita à mão, continua valendo.
      final was = before[g.files.first.$2.id];
      final same = was != null && was.$1.identified && was.$2.name == g.files.first.$2.name ? was.$1 : null;
      final known = knownId == null ? same : catalog[knownId];
      String id;
      bool tv;
      final retry = known != null && !known.identified && known.poster == null && now - known.metaAt > _day;
      if (known != null && !retry && (forced == null || known.id == forced || known.imdbId == forced)) {
        id = known.id;
        tv = known.isSeries;
      } else {
        onStatus?.call('Procurando capas: ${g.first.title} ($n de ${groups.length})');
        try {
          final m = forced != null ? await tmdb.resolve(forced) : await tmdb.match(g.first);
          if (m == null) {
            id = known?.id ?? 'x${sha1.convert(utf8.encode(e.key)).toString().substring(0, 16)}';
            tv = known?.isSeries ?? g.first.isEpisode;
          } else {
            tv = m.$1;
            id = '${tv ? 't' : 'm'}${m.$2}';
          }
        } catch (_) {
          if (known == null) {
            failedKeys.add(e.key);
            result.failed++;
            continue;
          }
          id = known.id;
          tv = known.isSeries;
        }
      }
      (work[id] ??= []).add(g);
      isSeries[id] = tv;
    }

    for (final e in work.entries) {
      try {
        await _merge(scope, e.key, isSeries[e.key]!, e.value, cats, catalog, result, now);
      } catch (_) {
        result.failed++; // outro aparelho gravou antes, ou a rede caiu; tenta de novo no próximo ciclo
      }
    }

    // Arquivos que sumiram desta origem.
    for (final t in catalog.values.toList()) {
      if (t.deleted || work.containsKey(t.id) || !t.allFiles.any((f) => f.scope == scope)) continue;
      if (t.keys.any(failedKeys.contains)) continue;
      final c = Title.fromMap(t.id, t.toMap(), updateTime: t.updateTime);
      _strip(c, scope);
      try {
        await save(c, catalog);
        c.deleted ? result.removed++ : result.updated++;
      } catch (_) {
        result.failed++;
      }
    }
    return result;
  }

  /// Completa a resolução com o que já se sabia, com a leitura do arquivo ou,
  /// por último, com o nome da pasta.
  Future<void> _measure(Iterable<TitleGroup> groups, Map<String, (Title, FileRef)> before) async {
    for (final g in groups) {
      for (final (i, (p, f)) in g.files.indexed) {
        if (f.measured > 0) continue;
        final old = before[f.id]?.$2;
        var q = old != null && old.size == f.size ? old.measured : 0;
        final tag = '${f.id}:${f.size}';
        if (q == 0 && probe != null && !_unreadable.contains(tag)) {
          q = await probe!(f.id);
          if (q == 0) _unreadable.add(tag);
        }
        if (q > 0) g.files[i] = (p, f.withQuality(q));
      }
    }
  }

  static void _strip(Title t, String scope) {
    t.files = [for (final f in t.files) if (f.scope != scope) f];
    for (final ep in t.episodes) {
      ep.files = [for (final f in ep.files) if (f.scope != scope) f];
    }
    t.episodes = [for (final ep in t.episodes) if (ep.files.isNotEmpty) ep];
    t.deleted = t.allFiles.isEmpty;
  }

  Future<void> _merge(String scope, String id, bool tv, List<TitleGroup> groups, Set<String> cats,
      Map<String, Title> catalog, SyncResult result, int now) async {
    final old = catalog[id];
    final before = old == null ? '' : jsonEncode(old.toMap());
    final t = old == null ? Title(id, tv) : Title.fromMap(id, old.toMap(), updateTime: old.updateTime);
    final isNew = old == null || old.deleted;
    final oldFiles = {for (final f in t.allFiles) '${f.scope}/${f.id}'};
    final oldEpisodes = {for (final e in t.episodes) e.key: e};
    final oldLast = {for (final e in t.episodes) e.key: e.last};
    _strip(t, scope);

    if (id.startsWith('x')) {
      t.name = groups.first.first.title;
      t.year = groups.first.first.year;
      if (now - t.metaAt > _day) t.metaAt = now;
      if (!tv && t.poster == null && groups.any((g) => g.first.category == 'Shows') && now - (_artTried[id] ?? 0) > _day) {
        try {
          if (!await _music.fill(t)) _artTried[id] = now;
        } catch (_) {} // sem resposta agora; o show entra assim mesmo e a próxima busca completa
      }
    } else {
      t.tmdbId = int.parse(id.substring(1));
      // Títulos novos, os de antes das sagas e da classificação, e uma revisão a cada duas semanas.
      if (t.metaAt == 0 || t.rated == null || !tv && t.sagaId == null || now - t.metaAt > 14 * _day) {
        try {
          await tmdb.fill(t);
        } catch (_) {
          if (t.metaAt == 0) rethrow;
        }
      }
    }

    final all = [for (final g in groups) ...g.files];
    if (tv) {
      final eps = {for (final e in t.episodes) e.key: e};
      var guess = 0;
      for (final (p, f) in all) {
        final s = p.season ?? 1, n = p.episode ?? ++guess;
        final k = Episode.keyOf(s, n);
        final ep = eps[k] ??= (oldEpisodes[k] ?? Episode(s, n));
        // Um arquivo só daquele episódio vale mais que um com vários juntos.
        if (ep.files.isEmpty || p.lastEpisode == null) ep.last = p.lastEpisode;
        ep.files = [...ep.files, f];
      }
      t.episodes = eps.values.toList()
        ..sort((a, b) {
          // Especiais (temporada 0) ficam no fim.
          final x = a.s == 0 ? 9999 : a.s, y = b.s == 0 ? 9999 : b.s;
          return x != y ? x.compareTo(y) : a.e.compareTo(b.e);
        });
      if (t.tmdbId != null) {
        final refreshed = t.metaAt >= now;
        final need = {
          for (final e in t.episodes)
            if (refreshed || !oldEpisodes.containsKey(e.key) || oldLast[e.key] != e.last) e.s
        };
        for (final s in need) {
          onStatus?.call('Organizando ${t.name}, temporada $s');
          final meta = await tmdb.season(t.tmdbId!, s);
          for (final e in t.episodes.where((e) => e.s == s)) {
            final m = meta[e.e];
            if (m == null) continue;
            final more = [for (var n = e.e + 1; n <= (e.last ?? 0); n++) ?meta[n]];
            e
              ..name = {m.name, for (final x in more) x.name}.where((n) => n.isNotEmpty).join(' / ')
              ..overview = m.overview
              ..still = m.still
              ..airDate = m.airDate
              ..runtime = more.fold(m.runtime, (a, x) => a + x.runtime);
          }
        }
      }
    } else {
      t.files = [...t.files, for (final (_, f) in all) f]..sort((a, b) => b.size.compareTo(a.size));
    }

    t.deleted = false;
    t.keys = ({...t.keys, for (final g in groups) g.first.key}.toList())..sort();
    final mine = {for (final (p, _) in all) if (cats.contains(p.category)) p.category!};
    t.cats = (mine.isEmpty && t.allFiles.any((f) => f.scope != scope) ? t.cats : mine.toList())..sort();
    if (isNew || t.allFiles.any((f) => !oldFiles.contains('${f.scope}/${f.id}'))) t.addedAt = now;

    if (jsonEncode(t.toMap()) == before) return;
    // Uma chave só pode pertencer a um título (caso de identificação corrigida).
    for (final other in catalog.values.toList()) {
      if (other.id == id || other.deleted || !other.keys.any(t.keys.contains)) continue;
      final o = Title.fromMap(other.id, other.toMap(), updateTime: other.updateTime);
      o.keys = [for (final k in o.keys) if (!t.keys.contains(k)) k];
      _strip(o, scope);
      await save(o, catalog);
    }
    await save(t, catalog);
    isNew ? result.added++ : result.updated++;
  }

  Future<void> save(Title t, Map<String, Title> catalog) async {
    await db.set('titles/${t.id}', {...t.toMap(), 'at': const ServerTime()},
        ifUpdateTime: t.updateTime.isEmpty ? null : t.updateTime, mustNotExist: t.updateTime.isEmpty);
    // Relido para guardar o updateTime exato, que protege a próxima gravação.
    final d = await db.get('titles/${t.id}');
    if (d != null) catalog[t.id] = Title.fromMap(t.id, d.data, updateTime: d.updateTime);
  }
}
