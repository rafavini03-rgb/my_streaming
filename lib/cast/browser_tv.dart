import 'dart:async';

import '../core/local_server.dart';
import 'cast.dart';

/// Para TVs que só têm navegador: a TV abre o endereço mostrado no celular e
/// passa a obedecer ao app.
class BrowserTvSession extends CastSession {
  final LocalServer server;
  Timer? _timer;
  BrowserTvSession(this.server);

  @override
  Future<void> connect() async {
    if (!server.tv.online) throw TimeoutException('Abra o endereço no navegador da TV primeiro');
  }

  @override
  Future<void> load(CastMedia x) async {
    server.tv
      ..url = x.url
      ..subUrl = x.subUrl
      ..title = x.title
      ..start = x.start.inMilliseconds / 1000
      ..playing = true
      ..ended = false
      ..error = null
      ..pos = 0
      ..dur = 0
      ..lastSeen = DateTime.now()
      ..version += 1;
    emit(CastStatus(CastState.loading, position: x.start, duration: x.duration ?? Duration.zero));
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) => _tick());
  }

  void _tick() {
    final t = server.tv;
    final pos = Duration(milliseconds: (t.pos * 1000).round()), dur = Duration(milliseconds: (t.dur * 1000).round());
    if (t.error != null || DateTime.now().difference(t.lastSeen) > const Duration(seconds: 20)) {
      _timer?.cancel();
      emit(CastStatus(CastState.error, position: last.position, duration: last.duration, message: t.error ?? 'A TV fechou a página.'));
    } else if (t.ended) {
      _timer?.cancel();
      emit(CastStatus(CastState.ended, position: dur, duration: dur));
    } else if (t.dur == 0) {
      emit(CastStatus(CastState.loading, position: last.position, duration: last.duration));
    } else {
      emit(CastStatus(t.paused ? CastState.paused : CastState.playing, position: pos, duration: dur));
    }
  }

  @override
  Future<void> play() async => server.tv.playing = true;
  @override
  Future<void> pause() async => server.tv.playing = false;
  @override
  Future<void> seek(Duration to) async => server.tv
    ..seekTo = to.inMilliseconds / 1000
    ..seekVersion += 1;
  @override
  Future<void> setVolume(double v) async {} // pelo controle da TV
  @override
  Future<void> stop() async {
    _timer?.cancel();
    server.tv
      ..url = null
      ..version += 1;
  }

  @override
  Future<void> dispose() async {
    _timer?.cancel();
    await super.dispose();
  }
}
