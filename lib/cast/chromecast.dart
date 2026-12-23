import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'cast.dart';

/// Mensagem do protocolo Google Cast v2 (protobuf escrito à mão, 6 campos).
class CastMessage {
  final String source, dest, ns, payload;
  const CastMessage(this.source, this.dest, this.ns, this.payload);

  Uint8List encode() {
    final b = BytesBuilder();
    void varint(int v) {
      while (v > 127) {
        b.addByte(v & 127 | 128);
        v >>= 7;
      }
      b.addByte(v);
    }

    void str(int field, String s) {
      final u = utf8.encode(s);
      b.addByte(field << 3 | 2);
      varint(u.length);
      b.add(u);
    }

    b.add([8, 0]); // protocol_version = CASTV2_1_0
    str(2, source);
    str(3, dest);
    str(4, ns);
    b.add([40, 0]); // payload_type = STRING
    str(6, payload);
    final body = b.takeBytes();
    return Uint8List.fromList([...(ByteData(4)..setUint32(0, body.length)).buffer.asUint8List(), ...body]);
  }

  static CastMessage decode(Uint8List d) {
    var i = 0;
    int varint() {
      var v = 0, shift = 0;
      while (true) {
        final x = d[i++];
        v |= (x & 127) << shift;
        if (x < 128) return v;
        shift += 7;
      }
    }

    final f = <int, String>{};
    while (i < d.length) {
      final tag = varint();
      if (tag & 7 == 0) {
        varint();
      } else if (tag & 7 == 2) {
        final n = varint();
        if (tag >> 3 != 7) f[tag >> 3] = utf8.decode(d.sublist(i, i + n), allowMalformed: true);
        i += n;
      } else {
        break;
      }
    }
    return CastMessage(f[2] ?? '', f[3] ?? '', f[4] ?? '', f[6] ?? '{}');
  }
}

class ChromecastSession extends CastSession {
  static const _conn = 'urn:x-cast:com.google.cast.tp.connection';
  static const _beat = 'urn:x-cast:com.google.cast.tp.heartbeat';
  static const _recv = 'urn:x-cast:com.google.cast.receiver';
  static const _media = 'urn:x-cast:com.google.cast.media';
  static const _app = 'CC1AD845'; // receptor padrão do Google

  final CastDevice device;
  SecureSocket? _sock;
  final _buf = BytesBuilder();
  final _pending = <int, Completer<Map>>{};
  Timer? _timer;
  int _req = 0;
  String? _transport, _session;
  int? _mediaSession;
  DateTime _lastSeen = DateTime.now();
  bool _closed = false;

  ChromecastSession(this.device);

  void _send(String dest, String ns, Map m) =>
      _sock?.add(CastMessage('sender-0', dest, ns, jsonEncode(m)).encode());

  Future<Map> _ask(String dest, String ns, Map m, {int seconds = 15}) {
    final id = ++_req;
    final c = _pending[id] = Completer<Map>();
    _send(dest, ns, {...m, 'requestId': id});
    return c.future.timeout(Duration(seconds: seconds), onTimeout: () {
      _pending.remove(id);
      throw TimeoutException('A TV não respondeu');
    });
  }

  @override
  Future<void> connect() async {
    // Todo Chromecast usa um certificado próprio, que não vem de uma
    // autoridade conhecida; por isso ele é aceito só nesta conexão local.
    _sock = await SecureSocket.connect(device.host, device.port == 0 ? 8009 : device.port,
        onBadCertificate: (_) => true, timeout: const Duration(seconds: 8));
    _sock!.listen(_onData, onError: (_) => _lost(), onDone: _lost);
    _send('receiver-0', _conn, {'type': 'CONNECT'});
    _timer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (t.tick % 5 == 0) {
        _send('receiver-0', _beat, {'type': 'PING'});
        if (DateTime.now().difference(_lastSeen) > const Duration(seconds: 20)) _lost();
      }
      if (_transport != null && _mediaSession != null) {
        _send(_transport!, _media, {'type': 'GET_STATUS', 'requestId': ++_req});
      }
    });
    final r = await _ask('receiver-0', _recv, {'type': 'LAUNCH', 'appId': _app}, seconds: 25);
    if (r['type'] == 'LAUNCH_ERROR') throw const SocketException('A TV recusou a conexão');
    _onReceiver(r);
    for (var i = 0; _transport == null && i < 40; i++) {
      await Future.delayed(const Duration(milliseconds: 250));
      if (_transport == null && i % 4 == 3) _onReceiver(await _ask('receiver-0', _recv, {'type': 'GET_STATUS'}));
    }
    if (_transport == null) throw const SocketException('O Chromecast não abriu o player');
  }

  void _onReceiver(Map m) {
    final apps = ((m['status'] as Map?)?['applications'] as List?) ?? const [];
    final app = apps.cast<Map>().where((a) => a['appId'] == _app).firstOrNull;
    if (app == null) {
      // Outra pessoa abriu outro aplicativo na TV.
      if (_transport != null) _lost();
      return;
    }
    if (_transport == app['transportId']) return;
    _transport = app['transportId'] as String;
    _session = app['sessionId'] as String;
    _send(_transport!, _conn, {'type': 'CONNECT'});
  }

  void _onData(Uint8List data) {
    _buf.add(data);
    var all = _buf.takeBytes();
    while (all.length >= 4) {
      final n = ByteData.sublistView(all).getUint32(0);
      if (all.length < 4 + n) break;
      _onMessage(CastMessage.decode(Uint8List.sublistView(all, 4, 4 + n)));
      all = Uint8List.sublistView(all, 4 + n);
    }
    _buf.add(all);
  }

  void _onMessage(CastMessage msg) {
    _lastSeen = DateTime.now();
    final m = jsonDecode(msg.payload) as Map;
    switch (m['type']) {
      case 'PING':
        _send(msg.source, _beat, {'type': 'PONG'});
      case 'RECEIVER_STATUS':
        _onReceiver(m);
      case 'MEDIA_STATUS':
        _onMedia(m);
      case 'CLOSE':
        if (msg.source == _transport) _lost();
    }
    _pending.remove(m['requestId'])?.complete(m);
  }

  void _onMedia(Map m) {
    final s = (m['status'] as List? ?? const []).cast<Map>().firstOrNull;
    if (s == null) return;
    _mediaSession = s['mediaSessionId'] as int?;
    final pos = Duration(milliseconds: (((s['currentTime'] as num?) ?? 0) * 1000).round());
    final d = (s['media'] as Map?)?['duration'] as num?;
    final dur = d == null ? last.duration : Duration(milliseconds: (d * 1000).round());
    switch (s['playerState']) {
      case 'PLAYING':
        emit(CastStatus(CastState.playing, position: pos, duration: dur));
      case 'PAUSED':
        emit(CastStatus(CastState.paused, position: pos, duration: dur));
      case 'BUFFERING' || 'LOADING':
        emit(CastStatus(CastState.loading, position: pos, duration: dur));
      case 'IDLE':
        if (s['idleReason'] == 'FINISHED') emit(CastStatus(CastState.ended, position: dur, duration: dur));
        if (s['idleReason'] == 'ERROR') {
          emit(CastStatus(CastState.error, duration: dur, message: 'O Chromecast não conseguiu abrir este formato de vídeo.'));
        }
        if (s['idleReason'] != null) _mediaSession = null;
    }
  }

  void _lost() {
    if (_closed) return;
    _closed = true;
    _timer?.cancel();
    _sock?.destroy();
    _sock = null;
    for (final c in _pending.values) {
      c.completeError(const SocketException('Conexão com a TV encerrada'));
    }
    _pending.clear();
    emit(CastStatus(CastState.error, position: last.position, duration: last.duration, message: 'A conexão com a TV foi encerrada.'));
  }

  @override
  Future<void> load(CastMedia x) async {
    emit(CastStatus(CastState.loading, position: x.start, duration: x.duration ?? Duration.zero));
    final r = await _ask(
        _transport!,
        _media,
        {
          'type': 'LOAD',
          'autoplay': true,
          'currentTime': x.start.inSeconds,
          if (x.subUrl != null) 'activeTrackIds': [1],
          'media': {
            'contentId': x.url,
            'contentUrl': x.url,
            'streamType': 'BUFFERED',
            'contentType': x.mime,
            'metadata': {
              'metadataType': 0,
              'title': x.title,
              if (x.subtitle != null) 'subtitle': x.subtitle,
              if (x.imageUrl != null) 'images': [{'url': x.imageUrl}],
            },
            if (x.subUrl != null)
              'tracks': [
                {'trackId': 1, 'type': 'TEXT', 'subtype': 'SUBTITLES', 'trackContentId': x.subUrl,
                 'trackContentType': 'text/vtt', 'name': 'Legenda', 'language': 'pt-BR'}
              ],
          },
        },
        seconds: 40);
    if (r['type'] != 'MEDIA_STATUS') {
      emit(const CastStatus(CastState.error, message: 'O Chromecast não conseguiu abrir este formato de vídeo.'));
    }
  }

  void _cmd(String type, [Map extra = const {}]) {
    if (_mediaSession == null || _transport == null) return;
    _send(_transport!, _media, {'type': type, 'mediaSessionId': _mediaSession, 'requestId': ++_req, ...extra});
  }

  @override
  Future<void> play() async => _cmd('PLAY');
  @override
  Future<void> pause() async => _cmd('PAUSE');
  @override
  Future<void> seek(Duration to) async => _cmd('SEEK', {'currentTime': to.inMilliseconds / 1000});
  @override
  Future<void> setVolume(double v) async =>
      _send('receiver-0', _recv, {'type': 'SET_VOLUME', 'requestId': ++_req, 'volume': {'level': v}});

  @override
  Future<void> stop() async {
    if (_session != null) _send('receiver-0', _recv, {'type': 'STOP', 'sessionId': _session, 'requestId': ++_req});
  }

  @override
  Future<void> dispose() async {
    _closed = true;
    _timer?.cancel();
    try {
      await _sock?.flush();
      await _sock?.close();
    } catch (_) {}
    _sock?.destroy();
    _sock = null;
    await super.dispose();
  }
}
