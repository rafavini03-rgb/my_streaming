# Meu Streaming

App de streaming pessoal para Android e Windows (Flutter). Os vídeos ficam no Google Drive ou no HD de um computador.

| Parte | Onde |
| --- | --- |
| Login, perfis, progresso, listas, sugestões | `lib/core/app.dart`, `lib/core/firebase.dart` (Firebase por REST) |
| Regras de acesso do Firestore | `firebase/firestore.rules` |
| Nome de arquivo para filme ou episódio | `lib/core/parser.dart` |
| Capas, sinopses e IMDb | `lib/core/tmdb.dart` |
| Sagas e aba Baixados | `Saga` em `lib/core/models.dart`, `lib/ui/shell.dart`, `lib/ui/downloads_ui.dart` |
| Login com Google | `lib/core/google_login.dart`, `tool/google_login/entrar.js` |
| Identificação manual, só do dono | `lib/ui/identify.dart`, `App.fixTitle` |
| Catálogo automático | `lib/core/sync.dart` |
| Vídeos do HD e repasse do Drive para a TV | `lib/core/local_server.dart` |
| Baixar para assistir sem internet, apagado em 30 dias | `lib/core/downloads.dart` |
| Chromecast, DLNA, navegador da TV | `lib/cast/` |
| Telas | `lib/ui/` |

## Gerar os instaladores

- Android: `flutter build apk --release --target-platform android-arm,android-arm64`
- Windows: `flutter build windows --release` (em um Windows com Visual Studio e "Desenvolvimento para desktop com C++")

`android/key.properties` e `android/meu-streaming.jks` assinam o app Android. Guarde os dois e não publique: sem eles, uma versão nova não instala por cima da antiga.

## Lançar uma versão

Suba `version` em `pubspec.yaml` (o número depois do `+` também) e envie para `main`. O GitHub compila o zip e o APK e publica os dois nas Releases do [Addes Launcher](https://github.com/rafavini03-rgb/addes-launcher), que atualiza os aparelhos. Sem subir a versão, nada novo é publicado lá.

Segredos usados, em Settings > Secrets and variables > Actions:

| Nome | Conteúdo |
| --- | --- |
| `LAUNCHER_TOKEN` | Token do GitHub com permissão "Contents: Read and write" só no `addes-launcher` |
| `ANDROID_JKS_BASE64` | `android/meu-streaming.jks` em Base64 |
| `ANDROID_KEY_PROPERTIES` | Todo o texto de `android/key.properties` |

## Testes

`flutter test` roda os testes de nomes de arquivo. Os de integração usam o emulador do Firebase e os servidores de mentira de `tool/lab`, com as variáveis `MS_*` de `lib/core/config.dart`; sem elas, são pulados.

## Login com Google

O app abre no navegador uma página servida por ele mesmo em `localhost` (`lib/core/google_login.dart`). A página usa o SDK do Firebase, já embutido em `assets/entrar.js`. Para gerar de novo, a partir de `tool/google_login/entrar.js`:

    npm i firebase@12 esbuild
    npx esbuild entrar.js --bundle --minify --format=iife --target=es2020 --legal-comments=eof --outfile=entrar.min.js

e copie o resultado para `assets/entrar.js`. No Firebase, só é preciso ativar o provedor Google.
