import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import 'cast.dart';
import 'dlna.dart';

/// Procura Chromecasts (mDNS) e Smart TVs (SSDP) na rede de casa.
/// As perguntas saem de uma porta comum e as respostas voltam direto para ela,
/// então não é preciso ocupar as portas 5353 e 1900, já usadas pelo sistema.
class Discovery {
  static Stream<CastDevice> search(http.Client client, {Duration time = const Duration(seconds: 6)}) {
    final out = StreamController<CastDevice>();
    final sockets = <RawDatagramSocket>[];
    final timers = <Timer>[];
    final seen = <String>{};
    final described = <String>{};

    void add(CastDevice d) {
      if (!out.isClosed && seen.add('${d.kind}${d.id}')) out.add(d);
    }

    void onPacket(Datagram d) {
      try {
        if (d.data.length > 4 && ascii.decode(d.data.sublist(0, 4), allowInvalid: true) == 'HTTP') {
          final loc = RegExp(r'^location:\s*(\S+)', caseSensitive: false, multiLine: true)
              .firstMatch(utf8.decode(d.data, allowMalformed: true))
              ?.group(1);
          final uri = Uri.tryParse(loc ?? '');
          // Só aceita um endereço do próprio aparelho que respondeu.
          if (uri == null || uri.host != d.address.address || !described.add('$uri')) return;
          DlnaSession.describe(uri, client).then((x) {
            if (x != null) add(x);
          }, onError: (_) {});
        } else {
          parseMdns(d.data, d.address.address).forEach(add);
        }
      } catch (_) {} // pacote de outro tipo
    }

    Future<void> run() async {
      final ips = [
        for (final i in await NetworkInterface.list(type: InternetAddressType.IPv4))
          for (final a in i.addresses) a
      ];
      for (final ip in ips) {
        try {
          final s = await RawDatagramSocket.bind(ip, 0);
          s.multicastHops = 4;
          s.listen((e) {
            if (e != RawSocketEvent.read) return;
            for (var d = s.receive(); d != null; d = s.receive()) {
              onPacket(d);
            }
          }, onError: (_) {});
          sockets.add(s);
        } on SocketException {
          continue;
        }
      }
      void ask() {
        for (final s in sockets) {
          try {
            s.send(mdnsQuery('_googlecast._tcp.local'), InternetAddress('224.0.0.251'), 5353);
            for (final st in ['urn:schemas-upnp-org:device:MediaRenderer:1', 'urn:schemas-upnp-org:service:AVTransport:1']) {
              s.send(
                  utf8.encode('M-SEARCH * HTTP/1.1\r\nHOST: 239.255.255.250:1900\r\nMAN: "ssdp:discover"\r\nMX: 2\r\nST: $st\r\n\r\n'),
                  InternetAddress('239.255.255.250'),
                  1900);
            }
          } on SocketException {
            continue;
          }
        }
      }

      ask();
      timers.add(Timer(const Duration(milliseconds: 700), ask));
      timers.add(Timer(const Duration(milliseconds: 2500), ask));
      timers.add(Timer(time, out.close));
    }

    out.onListen = () => run().catchError((_) {
          if (!out.isClosed) out.close();
        });
    out.onCancel = () {
      for (final t in timers) {
        t.cancel();
      }
      for (final s in sockets) {
        s.close();
      }
    };
    return out.stream;
  }

  static Uint8List mdnsQuery(String name) {
    final b = BytesBuilder()..add([0, 1, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0]);
    for (final l in name.split('.')) {
      b.addByte(l.length);
      b.add(ascii.encode(l));
    }
    b.add([0, 0, 12, 0x80, 1]); // PTR, resposta direta
    return b.takeBytes();
  }

  static List<CastDevice> parseMdns(Uint8List d, String from) {
    final v = ByteData.sublistView(d);
    var i = 12;
    String name() {
      final parts = <String>[];
      var at = i, jumped = false, hops = 0;
      while (true) {
        final n = d[at];
        if (n == 0) {
          at++;
          break;
        }
        if (n & 0xC0 == 0xC0) {
          final to = (n & 0x3F) << 8 | d[at + 1];
          if (!jumped) i = at + 2;
          jumped = true;
          at = to;
          if (++hops > 20) throw const FormatException();
          continue;
        }
        parts.add(utf8.decode(d.sublist(at + 1, at + 1 + n), allowMalformed: true));
        at += n + 1;
      }
      if (!jumped) i = at;
      return parts.join('.');
    }

    for (var q = v.getUint16(4); q > 0; q--) {
      name();
      i += 4;
    }
    final srv = <String, (String, int)>{}, txt = <String, Map<String, String>>{}, a = <String, String>{};
    final count = v.getUint16(6) + v.getUint16(8) + v.getUint16(10);
    for (var r = 0; r < count && i < d.length; r++) {
      final n = name();
      final type = v.getUint16(i), len = v.getUint16(i + 8);
      i += 10;
      final end = i + len;
      if (type == 33) {
        final port = v.getUint16(i + 4);
        i += 6;
        srv[n] = (name(), port);
      } else if (type == 16) {
        final m = <String, String>{};
        while (i < end) {
          final l = d[i++];
          final s = utf8.decode(d.sublist(i, i + l), allowMalformed: true);
          final eq = s.indexOf('=');
          if (eq > 0) m[s.substring(0, eq)] = s.substring(eq + 1);
          i += l;
        }
        txt[n] = m;
      } else if (type == 1) {
        a[n] = d.sublist(i, i + 4).join('.');
      }
      i = end;
    }
    return [
      for (final e in srv.entries)
        if (e.key.contains('_googlecast'))
          CastDevice(CastKind.chromecast, txt[e.key]?['id'] ?? e.key, txt[e.key]?['fn'] ?? e.key.split('.').first,
              a[e.value.$1] ?? from, port: e.value.$2)
    ];
  }
}
