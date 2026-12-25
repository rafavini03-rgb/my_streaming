import 'dart:convert';
import 'dart:io';

/// Endereços dos serviços. Em testes eles apontam para servidores locais,
/// por variáveis de ambiente; no uso normal valem os endereços oficiais.
class Endpoints {
  static String _v(String name, String def) {
    if (!Platform.isLinux) return def;
    return Platform.environment[name] ?? def;
  }

  static final auth = _v('MS_AUTH', 'https://identitytoolkit.googleapis.com');
  static final token = _v('MS_TOKEN', 'https://securetoken.googleapis.com');
  static final firestore = _v('MS_FIRESTORE', 'https://firestore.googleapis.com');
  static final drive = _v('MS_DRIVE', 'https://www.googleapis.com');
  static final driveToken = _v('MS_DRIVE_TOKEN', '');
  static final tmdb = _v('MS_TMDB', 'https://api.themoviedb.org');
  static final audioDb = _v('MS_AUDIODB', 'https://www.theaudiodb.com');
  static final deezer = _v('MS_DEEZER', 'https://api.deezer.com');
  static final images = _v('MS_IMAGES', 'https://image.tmdb.org');
}

/// Identifica o projeto Firebase. Não é segredo: quem protege os dados são as
/// regras do Firestore (firebase/firestore.rules).
class AppConfig {
  final String projectId;
  final String apiKey;
  const AppConfig(this.projectId, this.apiKey);

  /// Acervo que já vem no app, para ninguém precisar de código no primeiro uso.
  /// Os testes em Linux usam o emulador, então ali não vale.
  static final AppConfig? builtin = Platform.isLinux && Platform.environment.containsKey('MS_FIRESTORE')
      ? null
      : const AppConfig('my-streaming-62239', 'AIzaSyBkNKNrHnHF6QiCeI__CnSlq9RUCJ6Eaes');

  /// Aceita o código de convite ou o trecho `firebaseConfig` inteiro, como o
  /// Firebase mostra na tela.
  static AppConfig? parse(String text) {
    String? field(String n) => RegExp('$n["\']?\\s*:\\s*["\']([^"\']+)["\']').firstMatch(text)?[1];
    final p = field('projectId'), k = field('apiKey');
    return p != null && k != null ? AppConfig(p, k) : fromCode(text);
  }

  String toCode() => base64Url.encode(utf8.encode(jsonEncode({'p': projectId, 'k': apiKey}))).replaceAll('=', '');

  static AppConfig? fromCode(String code) {
    try {
      final m = jsonDecode(utf8.decode(base64Url.decode(base64Url.normalize(code.trim())))) as Map;
      final c = AppConfig(m['p'] as String, m['k'] as String);
      return c.projectId.isEmpty || c.apiKey.isEmpty ? null : c;
    } catch (_) {
      return null;
    }
  }
}
