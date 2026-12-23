import 'dart:async';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:xml/xml.dart';

import 'cast.dart';

String _time(Duration d) =>
    '${d.inHours}:${'${d.inMinutes % 60}'.padLeft(2, '0')}:${'${d.inSeconds % 60}'.padLeft(2, '0')}';

Duration parseDlnaTime(String? s) {
  final m = RegExp(r'^(\d+):(\d+):(\d+)').firstMatch(s ?? '');
  return m == null
      ? Duration.zero
      : Duration(hours: int.parse(m[1]!), minutes: int.parse(m[2]!), seconds: int.parse(m[3]!));
}

String? _text(XmlNode n, String tag) =>
    n.descendants.whereType<XmlElement>().where((e) => e.name.local == tag).firstOrNull?.innerText.trim();

/// Controla Smart TVs sem Android (Samsung, LG, Philips e outras) por DLNA.
/// A TV busca o vídeo sozinha; o celular só manda os comandos.
class DlnaSession extends CastSession {
  final CastDevice device;
  final http.Client client;
  Uri? _av, _rc;
  String _avType = '', _rcType = '';
  Timer? _timer;
  bool _busy = false, _started = false;
  int _failures = 0, _stopped = 0;
  Duration _known = Duration.zero;

  DlnaSession(this.device, this.client);

  /// Lê a descrição da TV. Nulo se ela não toca vídeo.
  static Future<CastDevice?> describe(Uri location, http.Client client) async {
    final r = await client.get(location).timeout(const Duration(seconds: 5));
    if (r.statusCode != 200) return null;
    final x = XmlDocument.parse(r.body);
    if (!r.body.contains(':service:AVTransport:')) return null;
    return CastDevice(CastKind.dlna, _text(x, 'UDN') ?? '$location', _text(x, 'friendlyName') ?? 'Smart TV',
        location.host, port: location.port, location: location);
  }

  @override
  Future<void> connect() async {
    final loc = device.location!;
    final r = await client.get(loc).timeout(const Duration(seconds: 8));
    final x = XmlDocument.parse(r.body);
    final base = Uri.tryParse(_text(x, 'URLBase') ?? '');
    final root = base != null && base.hasScheme ? base : loc;
    for (final s in x.descendants.whereType<XmlElement>().where((e) => e.name.local == 'service')) {
      final type = _text(s, 'serviceType') ?? '', url = _text(s, 'controlURL') ?? '';
      if (type.contains(':AVTransport:')) {
        _av = root.resolve(url);
        _avType = type;
      } else if (type.contains(':RenderingControl:')) {
        _rc = root.resolve(url);
        _rcType = type;
      }
    }
    if (_av == null) throw const SocketException('Esta TV não aceita vídeos');
  }

  Future<XmlDocument> _call(Uri url, String type, String action, Map<String, String> args) async {
    final b = XmlBuilder();
    b.processing('xml', 'version="1.0" encoding="utf-8"');
    b.element('s:Envelope', nest: () {
      b.attribute('xmlns:s', 'http://schemas.xmlsoap.org/soap/envelope/');
      b.attribute('s:encodingStyle', 'http://schemas.xmlsoap.org/soap/encoding/');
      b.element('s:Body', nest: () {
        b.element('u:$action', nest: () {
          b.attribute('xmlns:u', type);
          b.element('InstanceID', nest: '0');
          args.forEach((k, v) => b.element(k, nest: v));
        });
      });
    });
    final r = await client
        .post(url,
            headers: {'content-type': 'text/xml; charset="utf-8"', 'soapaction': '"$type#$action"'},
            body: b.buildDocument().toXmlString())
        .timeout(const Duration(seconds: 12));
    if (r.statusCode != 200) {
      final code = RegExp(r'<errorCode>(\d+)').firstMatch(r.body)?.group(1);
      throw HttpException('A TV recusou o comando $action (${code ?? r.statusCode})');
    }
    return XmlDocument.parse(r.body);
  }

  static String didl(CastMedia x) {
    final b = XmlBuilder();
    b.element('DIDL-Lite', nest: () {
      b.attribute('xmlns', 'urn:schemas-upnp-org:metadata-1-0/DIDL-Lite/');
      b.attribute('xmlns:dc', 'http://purl.org/dc/elements/1.1/');
      b.attribute('xmlns:upnp', 'urn:schemas-upnp-org:metadata-1-0/upnp/');
      b.attribute('xmlns:sec', 'http://www.sec.co.kr/');
      b.element('item', nest: () {
        b.attribute('id', '1');
        b.attribute('parentID', '0');
        b.attribute('restricted', '1');
        b.element('dc:title', nest: x.title);
        b.element('upnp:class', nest: 'object.item.videoItem.movie');
        if (x.imageUrl != null) b.element('upnp:albumArtURI', nest: x.imageUrl);
        if (x.subUrl != null) {
          b.element('sec:CaptionInfoEx', nest: () {
            b.attribute('sec:type', 'srt');
            b.text(x.subUrl!);
          });
        }
        b.element('res', nest: () {
          b.attribute('protocolInfo',
              'http-get:*:${x.mime}:DLNA.ORG_OP=01;DLNA.ORG_CI=0;DLNA.ORG_FLAGS=01700000000000000000000000000000');
          if (x.duration != null && x.duration! > Duration.zero) b.attribute('duration', '${_time(x.duration!)}.000');
          b.text(x.url);
        });
      });
    });
    return b.buildDocument().toXmlString();
  }

  @override
  Future<void> load(CastMedia x) async {
    _timer?.cancel();
    _started = false;
    _stopped = 0;
    _known = x.duration ?? Duration.zero;
    emit(CastStatus(CastState.loading, position: x.start, duration: _known));
    try {
      await _call(_av!, _avType, 'Stop', {});
    } catch (_) {} // normal quando nada está tocando
    await _call(_av!, _avType, 'SetAVTransportURI', {'CurrentURI': x.url, 'CurrentURIMetaData': didl(x)});
    await _call(_av!, _avType, 'Play', {'Speed': '1'});
    var resume = x.start > const Duration(seconds: 5) ? x.start : null;
    var ticks = 0;
    _timer = Timer.periodic(const Duration(seconds: 1), (_) async {
      if (_busy) return;
      _busy = true;
      try {
        await _poll();
        // Muitas TVs só aceitam avançar depois que o vídeo começou.
        if (resume != null && last.state == CastState.playing) {
          final to = resume!;
          resume = null;
          await seek(to);
        }
        if (!_started && ++ticks > 45) {
          emit(CastStatus(CastState.error, duration: _known, message: 'A TV não começou a tocar. Ela pode não aceitar este formato.'));
          _timer?.cancel();
        }
        _failures = 0;
      } catch (_) {
        if (++_failures >= 8) {
          _timer?.cancel();
          emit(CastStatus(CastState.error, position: last.position, duration: last.duration, message: 'A conexão com a TV foi perdida.'));
        }
      } finally {
        _busy = false;
      }
    });
  }

  Future<void> _poll() async {
    final state = _text(await _call(_av!, _avType, 'GetTransportInfo', {}), 'CurrentTransportState') ?? '';
    if (state == 'STOPPED' || state == 'NO_MEDIA_PRESENT') {
      if (!_started || ++_stopped < 2) return;
      _timer?.cancel();
      // Parou perto do fim: acabou. Antes disso: alguém parou pelo controle.
      final end = last.duration > Duration.zero && last.position >= last.duration * 0.95;
      emit(CastStatus(end ? CastState.ended : CastState.idle, position: last.position, duration: last.duration));
      return;
    }
    _stopped = 0;
    final p = await _call(_av!, _avType, 'GetPositionInfo', {});
    final dur = parseDlnaTime(_text(p, 'TrackDuration'));
    final pos = parseDlnaTime(_text(p, 'RelTime'));
    final d = dur > Duration.zero ? dur : _known;
    if (state == 'PLAYING') {
      _started = true;
      emit(CastStatus(CastState.playing, position: pos, duration: d));
    } else if (state.startsWith('PAUSED')) {
      emit(CastStatus(CastState.paused, position: pos, duration: d));
    } else {
      emit(CastStatus(CastState.loading, position: last.position, duration: d));
    }
  }

  @override
  Future<void> play() => _call(_av!, _avType, 'Play', {'Speed': '1'});
  @override
  Future<void> pause() => _call(_av!, _avType, 'Pause', {});
  @override
  Future<void> seek(Duration to) => _call(_av!, _avType, 'Seek', {'Unit': 'REL_TIME', 'Target': _time(to)});
  @override
  Future<void> setVolume(double v) async {
    if (_rc != null) await _call(_rc!, _rcType, 'SetVolume', {'Channel': 'Master', 'DesiredVolume': '${(v * 100).round()}'});
  }

  @override
  Future<void> stop() async {
    _timer?.cancel();
    if (_av != null) await _call(_av!, _avType, 'Stop', {});
  }

  @override
  Future<void> dispose() async {
    _timer?.cancel();
    await super.dispose();
  }
}
