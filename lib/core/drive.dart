import 'dart:convert';

import 'package:googleapis_auth/auth_io.dart' as ga;
import 'package:http/http.dart' as http;

import 'config.dart';
import 'firebase.dart' show ApiException;
import 'versions.dart' show qualityOf;

class ScannedFile {
  final String id, path;
  final int size;
  final int quality; // resolução que a origem já conhece; 0 se não souber
  const ScannedFile(this.id, this.path, this.size, [this.quality = 0]);
}

/// Leitura do Google Drive por uma "conta de serviço": um e-mail robô que só
/// enxerga as pastas que o dono compartilhar com ele, e só para leitura.
class DriveClient {
  final http.Client client;
  final ga.ServiceAccountCredentials _creds;
  final String email;
  ga.AccessCredentials? _access;
  Future<String>? _pending;

  DriveClient(String serviceAccountJson, this.client)
      : _creds = ga.ServiceAccountCredentials.fromJson(serviceAccountJson),
        email = (jsonDecode(serviceAccountJson) as Map)['client_email'] as String;

  Future<String> token({bool force = false}) {
    final a = _access;
    if (!force && a != null && a.accessToken.expiry.difference(DateTime.now().toUtc()) > const Duration(minutes: 5)) {
      return Future.value(a.accessToken.data);
    }
    return _pending ??= _fetch().whenComplete(() => _pending = null);
  }

  Future<String> _fetch() async {
    final c = Endpoints.driveToken.isEmpty ? client : _Redirect(client, Uri.parse(Endpoints.driveToken));
    _access = await ga.obtainAccessCredentialsViaServiceAccount(
        _creds, ['https://www.googleapis.com/auth/drive.readonly'], c);
    return _access!.accessToken.data;
  }

  Uri mediaUri(String id) =>
      Uri.parse('${Endpoints.drive}/drive/v3/files/${Uri.encodeComponent(id)}?alt=media&supportsAllDrives=true');

  Future<Map> _get(String path, Map<String, String> query) async {
    for (var attempt = 0;; attempt++) {
      final r = await client.get(Uri.parse('${Endpoints.drive}/drive/v3/$path').replace(queryParameters: query),
          headers: {'authorization': 'Bearer ${await token()}'}).timeout(const Duration(seconds: 30));
      if (r.statusCode == 200) return jsonDecode(utf8.decode(r.bodyBytes)) as Map;
      final limited = r.statusCode == 403 && r.body.contains('ateLimitExceeded');
      if ((r.statusCode == 429 || r.statusCode >= 500 || limited) && attempt < 4) {
        await Future.delayed(Duration(seconds: 1 << attempt));
        continue;
      }
      throw ApiException(r.statusCode, 'Google Drive respondeu ${r.statusCode}');
    }
  }

  static const _folder = 'application/vnd.google-apps.folder';

  /// Nome da pasta; falha se ela não foi compartilhada com o robô.
  Future<String> folderName(String id) async =>
      (await _get('files/${Uri.encodeComponent(id)}', {'fields': 'id,name', 'supportsAllDrives': 'true'}))['name'] as String;

  /// Todos os arquivos dentro da pasta, com subpastas.
  Future<List<ScannedFile>> listTree(String rootId) async {
    await folderName(rootId); // uma pasta sem acesso deve dar erro, não lista vazia
    final out = <ScannedFile>[];
    final seen = {rootId};
    var level = {rootId: ''};
    while (level.isNotEmpty) {
      final next = <String, String>{};
      final ids = level.keys.toList();
      for (var i = 0; i < ids.length; i += 30) {
        final q = ids.skip(i).take(30).map((id) => "'$id' in parents").join(' or ');
        String? page;
        do {
          final m = await _get('files', {
            'q': '($q) and trashed = false',
            'fields': 'nextPageToken,files(id,name,mimeType,size,parents,videoMediaMetadata(width,height))',
            'pageSize': '1000',
            'supportsAllDrives': 'true',
            'includeItemsFromAllDrives': 'true',
            'pageToken': ?page,
          });
          for (final f in m['files'] as List) {
            final parent = [for (final p in f['parents'] as List? ?? const []) if (level.containsKey(p)) p].firstOrNull;
            final prefix = parent == null ? '' : level[parent]!;
            final path = '$prefix${(f['name'] as String).replaceAll('/', '-')}';
            final id = f['id'] as String;
            if (f['mimeType'] == _folder) {
              if (seen.add(id)) next[id] = '$path/';
            } else {
              out.add(ScannedFile(id, path, int.tryParse('${f['size']}') ?? 0, _quality(f['videoMediaMetadata'])));
            }
          }
          page = m['nextPageToken'] as String?;
        } while (page != null);
      }
      level = next;
    }
    return out;
  }

  static int _quality(dynamic m) =>
      m is Map ? qualityOf((m['width'] as num?)?.toInt() ?? 0, (m['height'] as num?)?.toInt() ?? 0) : 0;

  /// Aceita o link da pasta ou só o código dela.
  static String? folderIdFrom(String text) {
    final m = RegExp(r'(?:folders/|[?&]id=)([\w-]{10,})').firstMatch(text);
    if (m != null) return m.group(1);
    return RegExp(r'^[\w-]{10,}$').hasMatch(text.trim()) ? text.trim() : null;
  }
}

class _Redirect extends http.BaseClient {
  final http.Client inner;
  final Uri target;
  _Redirect(this.inner, this.target);
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final r = http.Request(request.method, target)..headers.addAll(request.headers);
    r.bodyBytes = await request.finalize().toBytes();
    return inner.send(r);
  }
}
