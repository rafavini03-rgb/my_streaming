import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../native.dart';
import 'app.dart';
import 'firebase.dart';
import 'local_server.dart' show randomToken;
import 'models.dart';

enum DownloadState { waiting, waitingWifi, running, done, failed }

class DownloadItem {
  final String id, titleId, key, label;
  final FileRef file;
  final Map<String, dynamic> snapshot; // o título, para tocar mesmo se sair do catálogo
  bool allowMobile;
  DownloadState state;
  int received, total, doneAt;
  List<(String, String)> subs; // (nome do arquivo, idioma mostrado)
  String? error;
  DownloadItem(this.id, this.titleId, this.key, this.label, this.file, this.snapshot,
      {this.allowMobile = false, this.state = DownloadState.waiting, this.received = 0, this.total = 0, this.doneAt = 0, this.subs = const []});

  factory DownloadItem.fromMap(Map m) => DownloadItem(m['id'] as String, m['title'] as String, m['key'] as String,
      m['label'] as String, FileRef.fromMap(m['file'] as Map), Map<String, dynamic>.from(m['snap'] as Map),
      allowMobile: m['mobile'] == true,
      state: m['done'] == true ? DownloadState.done : m['failed'] == true ? DownloadState.failed : DownloadState.waiting,
      received: m['received'] as int? ?? 0,
      total: m['total'] as int? ?? 0,
      doneAt: m['doneAt'] as int? ?? 0,
      subs: [for (final s in m['subs'] as List? ?? const []) ('${(s as List)[0]}', '${s[1]}')]);

  Map<String, dynamic> toMap() => {
        'id': id, 'title': titleId, 'key': key, 'label': label, 'file': file.toMap(), 'snap': snapshot, 'mobile': allowMobile,
        'done': state == DownloadState.done, 'failed': state == DownloadState.failed, 'received': received, 'total': total,
        'doneAt': doneAt, 'subs': [for (final s in subs) [s.$1, s.$2]],
      };

  bool get done => state == DownloadState.done;
  double? get fraction => total <= 0 ? null : (received / total).clamp(0, 1).toDouble();
  DateTime get expires => DateTime.fromMillisecondsSinceEpoch(doneAt).add(Downloads.keep);
  int get daysLeft => (expires.difference(DateTime.now()).inMinutes / 1440).ceil();
}

/// Vídeos guardados no aparelho para assistir sem internet. Um por vez, com
/// retomada de onde parou, e apagados sozinhos 30 dias depois de baixados.
class Downloads extends ChangeNotifier {
  static const keep = Duration(days: 30);
  final App app;
  late Directory dir;
  final List<DownloadItem> items = [];
  Timer? _timer;
  bool _working = false;
  String? _cancelled;
  Future<void> _saving = Future.value();

  Downloads(this.app);

  File get _index => File(p.join(dir.path, 'downloads.json'));

  Future<void> open(Directory where) async {
    dir = where;
    await dir.create(recursive: true);
    items.clear();
    try {
      items.addAll([for (final m in jsonDecode(await _index.readAsString()) as List) DownloadItem.fromMap(m as Map)]);
    } catch (_) {} // ainda não há downloads
    await cleanup();
    _timer?.cancel();
    // Retoma o que esperava Wi-Fi e apaga o que venceu com o app aberto.
    _timer = Timer.periodic(const Duration(seconds: 30), (t) {
      if (t.tick % 60 == 0) cleanup();
      work();
    });
  }

  String _path(DownloadItem i) => p.join(dir.path, '${i.id}.${i.file.ext.isEmpty ? 'mp4' : i.file.ext}');
  File _part(DownloadItem i) => File('${_path(i)}.part');

  DownloadItem? find(String titleId, String key) =>
      items.where((i) => i.titleId == titleId && i.key == key).firstOrNull;

  /// Vídeo já guardado neste aparelho, se houver.
  Playable? local(FileRef f) {
    final i = items.where((i) => i.done && i.file.scope == f.scope && i.file.id == f.id).firstOrNull;
    if (i == null || !File(_path(i)).existsSync()) return null;
    return Playable(_path(i), [for (final s in i.subs) (Uri.file(p.join(dir.path, s.$1)).toString(), s.$2)]);
  }

  PlayTarget? target(DownloadItem i) {
    var t = app.catalog[i.titleId];
    if (t == null || t.deleted || (i.key != 'm' && t.episode(i.key) == null)) t = Title.fromMap(i.titleId, i.snapshot);
    final x = app.stateOf(i.titleId).progress[i.key];
    return PlayTarget(t, i.key == 'm' ? null : t.episode(i.key), x != null && x.done ? null : x);
  }

  Future<void> add(Title t, Episode? e, FileRef f, {bool allowMobile = false}) async {
    final key = e?.key ?? 'm';
    if (find(t.id, key) != null) return;
    final snap = Title.fromMap(t.id, t.toMap());
    if (e == null) {
      snap.files = [f];
    } else {
      snap.episodes = [Episode.fromMap(e.toMap())..files = [f]];
    }
    items.add(DownloadItem(randomToken(9), t.id, key, PlayTarget(t, e, null).label, f, snap.toMap(),
        allowMobile: allowMobile, total: f.size));
    // Quem baixa uma versão quer assistir a ela, e não a outra pela internet.
    if (e == null && t.files.length > 1) await app.chooseVersion(t, f);
    notifyListeners();
    await _save();
    unawaited(work());
  }

  Future<void> remove(DownloadItem i) async {
    if (i.state == DownloadState.running) _cancelled = i.id;
    items.remove(i);
    notifyListeners();
    await _erase(i);
    await _save();
  }

  Future<void> retry(DownloadItem i, {bool allowMobile = false}) async {
    i
      ..state = DownloadState.waiting
      ..error = null
      ..allowMobile = i.allowMobile || allowMobile;
    notifyListeners();
    await _save();
    unawaited(work());
  }

  Future<void> clear() async {
    for (final i in items.toList()) {
      await remove(i);
    }
  }

  /// Apaga os vencidos e qualquer arquivo sem dono na pasta.
  Future<void> cleanup() async {
    final now = DateTime.now();
    for (final i in items.toList()) {
      if (i.done && (!now.isBefore(i.expires) || !File(_path(i)).existsSync())) {
        items.remove(i);
        await _erase(i);
      }
    }
    final ids = {for (final i in items) i.id};
    await for (final f in dir.list()) {
      final n = p.basename(f.path);
      if (f is File && !n.startsWith('downloads.json') && !ids.any(n.startsWith)) await f.delete().catchError((_) => f);
    }
    await _save();
    notifyListeners();
  }

  Future<void> _erase(DownloadItem i) async {
    for (final f in [File(_path(i)), _part(i), for (final s in i.subs) File(p.join(dir.path, s.$1))]) {
      try {
        if (await f.exists()) await f.delete();
      } on FileSystemException {
        // aberto no player; a limpeza seguinte apaga
      }
    }
  }

  Future<void> _save() {
    final text = jsonEncode([for (final i in items) i.toMap()]);
    return _saving = _saving.then((_) async {
      final tmp = File('${_index.path}.tmp');
      await tmp.writeAsString(text, flush: true);
      await tmp.rename(_index.path);
    }).catchError((Object e) => debugPrint('downloads: $e'));
  }

  Future<void> work() async {
    if (_working || app.auth?.session == null || app.offline) return;
    _working = true;
    // O que falhar agora (o computador do HD desligado, por exemplo) dá a vez
    // aos outros e é tentado de novo na próxima passada, em 30 segundos.
    final tried = <String>{};
    try {
      while (true) {
        final metered = await Native.isMetered();
        DownloadItem? next;
        for (final i in items) {
          if (tried.contains(i.id)) continue;
          if (i.state != DownloadState.waiting && i.state != DownloadState.waitingWifi) continue;
          if (metered && !i.allowMobile) {
            i.state = DownloadState.waitingWifi;
          } else {
            next ??= i;
          }
        }
        notifyListeners();
        if (next == null) break;
        await Native.downloadStarted(next.label);
        if (!await _run(next)) tried.add(next.id);
        await _save();
        notifyListeners();
      }
    } catch (e) {
      debugPrint('downloads: $e');
    } finally {
      _working = false;
      await Native.downloadStopped();
    }
  }

  /// Baixa um item. Falso quando não deu agora e vale tentar mais tarde.
  Future<bool> _run(DownloadItem i) async {
    i
      ..state = DownloadState.running
      ..error = null;
    _cancelled = null;
    notifyListeners();
    final http = HttpClient()..connectionTimeout = const Duration(seconds: 15);
    IOSink? out;
    try {
      final v = await app.resolve(i.file, saved: false);
      final part = _part(i);
      var have = await part.exists() ? await part.length() : 0;
      if (i.total > 0 && have > i.total) {
        await part.delete();
        have = 0;
      }
      if (i.total <= 0 || have < i.total) {
        final req = await http.getUrl(Uri.parse(v.url));
        if (have > 0) req.headers.set('range', 'bytes=$have-');
        final r = await req.close();
        if (r.statusCode != 200 && r.statusCode != 206) {
          await r.drain<void>();
          if (r.statusCode == 404) return _fail(i, 'O vídeo não está mais disponível.');
          if (r.statusCode == 403) return _fail(i, 'O acesso ao vídeo foi recusado. Tente mais tarde.');
          if (r.statusCode == 416) await part.delete(); // o arquivo mudou; recomeça
          return _pause(i);
        }
        if (r.statusCode == 200) have = 0;
        if (r.contentLength > 0) i.total = have + r.contentLength;
        i.received = have;
        out = part.openWrite(mode: have > 0 ? FileMode.append : FileMode.write);
        var pending = 0;
        var shown = DateTime.now(), checked = shown;
        await for (final c in r.timeout(const Duration(seconds: 60))) {
          if (_cancelled == i.id) break;
          out.add(c);
          i.received += c.length;
          pending += c.length;
          if (pending > 4 << 20) {
            await out.flush(); // segura a rede no ritmo do disco
            pending = 0;
          }
          final now = DateTime.now();
          if (now.difference(shown).inMilliseconds > 500) {
            shown = now;
            notifyListeners();
          }
          if (!i.allowMobile && now.difference(checked).inSeconds >= 5) {
            checked = now;
            if (await Native.isMetered()) {
              i.state = DownloadState.waitingWifi;
              break;
            }
          }
        }
        await out.close();
        out = null;
      }
      if (_cancelled == i.id) {
        await _erase(i);
        return true;
      }
      if (i.state == DownloadState.waitingWifi) return true;
      final size = await part.length();
      if (i.total > 0 && size != i.total) return _pause(i);
      final subs = <(String, String)>[];
      for (final (n, s) in v.subs.indexed) {
        try {
          final r = await (await http.getUrl(Uri.parse(s.$1))).close();
          if (r.statusCode != 200) {
            await r.drain<void>();
            continue;
          }
          final name = '${i.id}-$n.vtt';
          await r.pipe(File(p.join(dir.path, name)).openWrite());
          subs.add((name, s.$2));
        } on IOException {
          continue; // o vídeo vale mesmo sem a legenda
        }
      }
      i.subs = subs;
      await part.rename(_path(i));
      if (_cancelled == i.id) {
        await _erase(i);
        return true;
      }
      i
        ..received = size
        ..total = size
        ..doneAt = DateTime.now().millisecondsSinceEpoch
        ..state = DownloadState.done;
      return true;
    } on FileSystemException {
      return _fail(i, 'Não consegui gravar. Confira o espaço livre neste aparelho.');
    } catch (e) {
      return _pause(i, e is ApiException && e.status == 0 ? e.code : null);
    } finally {
      http.close(force: true);
      try {
        await out?.close();
      } catch (_) {}
    }
  }

  bool _fail(DownloadItem i, String why) {
    i
      ..state = DownloadState.failed
      ..error = why;
    return true;
  }

  bool _pause(DownloadItem i, [String? why]) {
    i
      ..state = DownloadState.waiting
      ..error = why;
    return false;
  }
}
