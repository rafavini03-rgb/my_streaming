import 'dart:async';

import 'package:flutter/foundation.dart';

import '../core/app.dart';
import '../core/local_server.dart';
import '../core/models.dart';
import '../native.dart';
import 'browser_tv.dart';
import 'cast.dart';
import 'chromecast.dart';
import 'dlna.dart';

/// Mantém o vídeo na TV enquanto a pessoa usa o app ou o celular.
class CastController extends ChangeNotifier {
  CastSession? _session;
  StreamSubscription<CastStatus>? _sub;
  CastDevice? device;
  PlayTarget? playing;
  CastStatus status = const CastStatus(CastState.idle);
  bool connecting = false;
  String? error;
  int _saved = 0;
  double volume = 0.5;

  bool get active => _session != null;

  Future<void> connect(CastDevice d) async {
    await disconnect();
    error = null;
    connecting = true;
    device = d;
    notifyListeners();
    final s = switch (d.kind) {
      CastKind.chromecast => ChromecastSession(d),
      CastKind.dlna => DlnaSession(d, app.client),
      CastKind.browser => BrowserTvSession(app.server),
    };
    try {
      await s.connect();
      _session = s;
      _sub = s.status.listen(_onStatus);
    } catch (_) {
      device = null;
      await s.dispose();
      rethrow;
    } finally {
      connecting = false;
      notifyListeners();
    }
  }

  Future<void> play(PlayTarget t, {FileRef? file, Duration? from}) async {
    final s = _session!;
    playing = t;
    error = null;
    final f = file ?? best(t.files);
    status = const CastStatus(CastState.loading);
    notifyListeners();
    // O serviço em segundo plano impede o Android de parar a transmissão
    // quando a tela apaga ou outro aplicativo é aberto.
    await Native.castStarted(t.label, device!.name);
    try {
      final v = await app.resolve(f, forHost: device!.host);
      final saved = t.progress;
      await s.load(CastMedia(v.url, t.title.name, mimeOf(f.name),
          subtitle: t.episode == null ? null : 'T${t.episode!.s}:E${t.episode!.e} ${t.episode!.title}',
          imageUrl: imageUrl(t.title.poster, 'w500'),
          subUrl: v.subs.firstOrNull?.$1,
          start: from ?? Duration(seconds: saved == null ? 0 : saved.pos),
          duration: saved == null || saved.dur == 0 ? null : Duration(seconds: saved.dur)));
    } catch (_) {
      status = const CastStatus(CastState.idle);
      playing = null;
      await Native.castStopped();
      notifyListeners();
      rethrow;
    }
  }

  /// Para TV, MP4 é o que mais aparelhos aceitam; depois, 1080p antes de 4K.
  static FileRef best(List<FileRef> files) {
    int score(FileRef f) => (const {'mp4', 'm4v'}.contains(f.ext) ? 10 : 0) + (f.quality == '2160p' ? 0 : 3) + (f.isDrive ? 0 : 1);
    return files.reduce((a, b) => score(b) > score(a) ? b : a);
  }

  void _onStatus(CastStatus s) {
    final changed = s.state != status.state;
    status = s;
    final t = playing;
    if (t != null && s.duration > Duration.zero) {
      final now = DateTime.now().millisecondsSinceEpoch;
      if (s.state == CastState.ended) {
        app.setProgress(t.title.id, t.key, s.duration, s.duration);
        final next = t.episode == null ? null : t.title.nextAfter(t.episode!);
        if (next != null) {
          play(PlayTarget(t.title, next, null)).catchError((Object e) {
            error = '$e';
            notifyListeners();
          });
          return;
        }
      } else if ((changed && s.state != CastState.loading || now - _saved > 30000) && s.position.inSeconds > 5) {
        _saved = now;
        app.setProgress(t.title.id, t.key, s.position, s.duration);
      }
    }
    if (s.state == CastState.error) {
      error = s.message;
      playing = null;
      Native.castStopped();
      // Formato recusado mantém a TV conectada para tentar outro vídeo.
      if (s.message?.contains('conexão') ?? false) disconnect();
    } else if (s.state == CastState.ended || s.state == CastState.idle) {
      playing = null;
      Native.castStopped();
    }
    notifyListeners();
  }

  void toggle() => _try(() => status.state == CastState.paused ? _session!.play() : _session!.pause());
  void seek(Duration d) => _try(() => _session!.seek(d < Duration.zero ? Duration.zero : d));
  void setVolume(double v) {
    volume = v;
    notifyListeners();
    _try(() => _session!.setVolume(v));
  }

  Future<void> _try(Future<void> Function() f) async {
    if (_session == null) return;
    try {
      await f();
    } catch (_) {
      error = 'A TV não respondeu a esse comando.';
      notifyListeners();
    }
  }

  Future<void> disconnect() async {
    final s = _session;
    if (s == null) return;
    final t = playing;
    if (t != null && status.position.inSeconds > 5 && status.duration > Duration.zero) {
      unawaited(app.setProgress(t.title.id, t.key, status.position, status.duration));
    }
    _session = null;
    device = null;
    playing = null;
    status = const CastStatus(CastState.idle);
    await _sub?.cancel();
    unawaited(Native.castStopped());
    notifyListeners();
    try {
      await s.stop();
    } catch (_) {}
    await s.dispose();
  }
}

final cast = CastController();
