import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'config.dart';

class ApiException implements Exception {
  final int status;
  final String code;
  ApiException(this.status, this.code);
  bool get denied => status == 403;
  bool get notFound => status == 404;
  @override
  String toString() => 'ApiException($status, $code)';
}

String _errorCode(String body) {
  try {
    var m = jsonDecode(body);
    if (m is List) m = m.first;
    final e = (m as Map)['error'];
    if (e is Map) return '${e['message'] ?? e['status']}';
    return '$e';
  } catch (_) {
    return 'resposta inesperada';
  }
}

class Session {
  final String uid;
  final String email;
  final String refreshToken;
  String idToken;
  DateTime expires;
  Session(this.uid, this.email, this.refreshToken, this.idToken, this.expires);
}

/// Login por e-mail e senha usando a API REST do Firebase Authentication,
/// igual no Android e no Windows.
class FirebaseAuthApi {
  final AppConfig config;
  final http.Client client;
  Session? session;
  Future<void>? _refreshing;
  FirebaseAuthApi(this.config, this.client);

  Future<Map<String, dynamic>> _call(String method, Map<String, dynamic> body) async {
    final r = await client
        .post(Uri.parse('${Endpoints.auth}/v1/accounts:$method?key=${config.apiKey}'),
            headers: {'content-type': 'application/json', 'x-firebase-locale': 'pt-BR'}, body: jsonEncode(body))
        .timeout(const Duration(seconds: 20));
    if (r.statusCode != 200) throw ApiException(r.statusCode, _errorCode(r.body));
    return jsonDecode(r.body) as Map<String, dynamic>;
  }

  void _accept(Map<String, dynamic> m) {
    session = Session(m['localId'] as String, (m['email'] as String).toLowerCase(), m['refreshToken'] as String,
        m['idToken'] as String, DateTime.now().add(Duration(seconds: int.parse('${m['expiresIn']}'))));
  }

  Future<void> signIn(String email, String password) async =>
      _accept(await _call('signInWithPassword', {'email': email, 'password': password, 'returnSecureToken': true}));

  Future<void> signUp(String email, String password) async {
    _accept(await _call('signUp', {'email': email, 'password': password, 'returnSecureToken': true}));
    await sendVerification();
  }

  Future<void> sendVerification() async =>
      _call('sendOobCode', {'requestType': 'VERIFY_EMAIL', 'idToken': await token()});

  Future<void> resetPassword(String email) => _call('sendOobCode', {'requestType': 'PASSWORD_RESET', 'email': email});

  Future<bool> emailVerified() async {
    await refresh();
    final m = await _call('lookup', {'idToken': session!.idToken});
    return ((m['users'] as List).first as Map)['emailVerified'] == true;
  }

  Future<void> restore(String uid, String email, String refreshToken) async {
    session = Session(uid, email, refreshToken, '', DateTime(2000));
  }

  Future<void> refresh() => _refreshing ??= _doRefresh().whenComplete(() => _refreshing = null);

  Future<void> _doRefresh() async {
    final s = session!;
    final r = await client.post(Uri.parse('${Endpoints.token}/v1/token?key=${config.apiKey}'),
        body: {'grant_type': 'refresh_token', 'refresh_token': s.refreshToken}).timeout(const Duration(seconds: 20));
    if (r.statusCode != 200) throw ApiException(r.statusCode, _errorCode(r.body));
    final m = jsonDecode(r.body) as Map;
    s.idToken = m['id_token'] as String;
    s.expires = DateTime.now().add(Duration(seconds: int.parse('${m['expires_in']}')));
  }

  Future<String> token() async {
    final s = session;
    if (s == null) throw ApiException(401, 'sem sessão');
    if (s.expires.difference(DateTime.now()) < const Duration(minutes: 5)) await refresh();
    return s.idToken;
  }
}

class Doc {
  final String path;
  final Map<String, dynamic> data;
  final String updateTime;
  Doc(this.path, this.data, this.updateTime);
  String get id => path.split('/').last;
}

/// Valor especial: o horário é preenchido pelo servidor.
class ServerTime {
  const ServerTime();
}

class Firestore {
  final AppConfig config;
  final FirebaseAuthApi auth;
  final http.Client client;
  Firestore(this.config, this.auth, this.client);

  String get _root => 'projects/${config.projectId}/databases/(default)/documents';
  String get _base => '${Endpoints.firestore}/v1/$_root';

  static Map<String, dynamic> encode(dynamic v) => switch (v) {
        null => {'nullValue': null},
        bool b => {'booleanValue': b},
        int i => {'integerValue': '$i'},
        double d => {'doubleValue': d},
        String s => {'stringValue': s},
        DateTime t => {'timestampValue': t.toUtc().toIso8601String()},
        List l => {
            'arrayValue': {'values': l.map(encode).toList()}
          },
        Map m => {
            'mapValue': {
              'fields': {for (final e in m.entries) '${e.key}': encode(e.value)}
            }
          },
        _ => throw ArgumentError('tipo não suportado: ${v.runtimeType}'),
      };

  static dynamic decode(Map v) {
    final k = v.keys.first as String;
    final x = v[k];
    return switch (k) {
      'integerValue' => int.parse('$x'),
      'doubleValue' => (x as num).toDouble(),
      'arrayValue' => [for (final e in (x as Map)['values'] as List? ?? const []) decode(e as Map)],
      'mapValue' => decodeFields((x as Map)['fields'] as Map?),
      'nullValue' => null,
      _ => x, // string, boolean e timestamp (texto ISO)
    };
  }

  static Map<String, dynamic> decodeFields(Map? f) =>
      {for (final e in (f ?? const {}).entries) e.key as String: decode(e.value as Map)};

  Doc _doc(Map m) => Doc((m['name'] as String).split('/documents/').last, decodeFields(m['fields'] as Map?),
      '${m['updateTime'] ?? ''}');

  Future<dynamic> _send(String method, String url, [Object? body]) async {
    for (var attempt = 0;; attempt++) {
      final req = http.Request(method, Uri.parse(url));
      req.headers['authorization'] = 'Bearer ${await auth.token()}';
      if (body != null) {
        req.headers['content-type'] = 'application/json';
        req.body = jsonEncode(body);
      }
      final r = await http.Response.fromStream(await client.send(req).timeout(const Duration(seconds: 30)));
      if (r.statusCode < 300) return jsonDecode(utf8.decode(r.bodyBytes));
      if ((r.statusCode == 429 || r.statusCode >= 500) && attempt < 2) {
        await Future.delayed(Duration(seconds: 1 << attempt));
        continue;
      }
      throw ApiException(r.statusCode, _errorCode(r.body));
    }
  }

  Future<Doc?> get(String path) async {
    try {
      return _doc(await _send('GET', '$_base/${Uri.encodeFull(path)}') as Map);
    } on ApiException catch (e) {
      if (e.notFound) return null;
      rethrow;
    }
  }

  Future<List<Doc>> list(String collection) async {
    final out = <Doc>[];
    String? page;
    do {
      final m = await _send('GET',
          '$_base/${Uri.encodeFull(collection)}?pageSize=300${page == null ? '' : '&pageToken=${Uri.encodeQueryComponent(page)}'}') as Map;
      out.addAll([for (final d in m['documents'] as List? ?? const []) _doc(d as Map)]);
      page = m['nextPageToken'] as String?;
    } while (page != null);
    return out;
  }

  /// Só o que mudou depois de [since] (campo `at`, horário do servidor).
  Future<List<Doc>> changedSince(String collection, String? since) async {
    final cut = collection.lastIndexOf('/');
    final parent = cut < 0 ? '' : '/${collection.substring(0, cut)}';
    final r = await _send('POST', '$_base$parent:runQuery', {
      'structuredQuery': {
        'from': [
          {'collectionId': collection.substring(cut + 1)}
        ],
        if (since != null)
          'where': {
            'fieldFilter': {
              'field': {'fieldPath': 'at'},
              'op': 'GREATER_THAN',
              'value': {'timestampValue': since}
            }
          },
        'orderBy': [
          {
            'field': {'fieldPath': 'at'}
          }
        ],
      }
    }) as List;
    return [
      for (final e in r)
        if ((e as Map)['document'] != null) _doc(e['document'] as Map)
    ];
  }

  /// Grava [data]. Com [merge], altera só os campos dados; chaves com ponto
  /// ("p.s1e2") alteram um item dentro de um mapa.
  Future<void> set(String path, Map<String, dynamic> data,
      {bool merge = false, String? ifUpdateTime, bool mustNotExist = false}) async {
    final fields = <String, dynamic>{};
    final mask = <String>[];
    final transforms = [];
    data.forEach((k, v) {
      if (v is ServerTime) {
        transforms.add({'fieldPath': k, 'setToServerValue': 'REQUEST_TIME'});
        return;
      }
      mask.add(k);
      final parts = k.split('.');
      var target = fields;
      for (final p in parts.take(parts.length - 1)) {
        final node = target.putIfAbsent(p, () => {'mapValue': {'fields': <String, dynamic>{}}}) as Map;
        target = (node['mapValue'] as Map)['fields'] as Map<String, dynamic>;
      }
      target[parts.last] = encode(v);
    });
    await _send('POST', '$_base:commit', {
      'writes': [
        {
          'update': {'name': '$_root/$path', 'fields': fields},
          if (merge) 'updateMask': {'fieldPaths': mask},
          if (transforms.isNotEmpty) 'updateTransforms': transforms,
          if (mustNotExist) 'currentDocument': {'exists': false},
          if (ifUpdateTime != null) 'currentDocument': {'updateTime': ifUpdateTime},
        }
      ]
    });
  }

  Future<List<Doc>> mySuggestions(String uid) async {
    final r = await _send('POST', '$_base:runQuery', {
      'structuredQuery': {
        'from': [
          {'collectionId': 'suggestions'}
        ],
        'where': {
          'fieldFilter': {
            'field': {'fieldPath': 'uid'},
            'op': 'EQUAL',
            'value': {'stringValue': uid}
          }
        },
      }
    }) as List;
    return [
      for (final e in r)
        if ((e as Map)['document'] != null) _doc(e['document'] as Map)
    ];
  }

  Future<void> delete(String path) => _send('DELETE', '$_base/${Uri.encodeFull(path)}');
}
