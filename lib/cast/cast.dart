import 'dart:async';

/// O vídeo que vai para a TV.
class CastMedia {
  final String url, title, mime;
  final String? subtitle, imageUrl, subUrl;
  final Duration start;
  final Duration? duration;
  const CastMedia(this.url, this.title, this.mime,
      {this.subtitle, this.imageUrl, this.subUrl, this.start = Duration.zero, this.duration});
}

enum CastState { idle, loading, playing, paused, ended, error }

class CastStatus {
  final CastState state;
  final Duration position, duration;
  final String? message;
  const CastStatus(this.state, {this.position = Duration.zero, this.duration = Duration.zero, this.message});
}

enum CastKind { chromecast, dlna, browser }

/// Uma TV encontrada na rede.
class CastDevice {
  final CastKind kind;
  final String id, name, host;
  final int port;
  final Uri? location;
  const CastDevice(this.kind, this.id, this.name, this.host, {this.port = 0, this.location});
  String get kindLabel => switch (kind) {
        CastKind.chromecast => 'Chromecast / Google Cast',
        CastKind.dlna => 'Smart TV (DLNA)',
        CastKind.browser => 'Navegador da TV',
      };
}

abstract class CastSession {
  final _status = StreamController<CastStatus>.broadcast();
  CastStatus last = const CastStatus(CastState.idle);
  Stream<CastStatus> get status => _status.stream;
  void emit(CastStatus s) {
    last = s;
    if (!_status.isClosed) _status.add(s);
  }

  Future<void> connect();
  Future<void> load(CastMedia media);
  Future<void> play();
  Future<void> pause();
  Future<void> seek(Duration to);
  Future<void> setVolume(double v); // 0 a 1
  Future<void> stop();
  Future<void> dispose() async => _status.close();
}
