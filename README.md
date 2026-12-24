# Meu Streaming

App de streaming pessoal para Android e Windows (Flutter). Os vídeos ficam no Google Drive ou no HD de um computador.

| Parte | Onde |
| --- | --- |
| Login, perfis, progresso, listas, sugestões | `lib/core/app.dart`, `lib/core/firebase.dart` (Firebase por REST) |
| Regras de acesso do Firestore | `firebase/firestore.rules` |
| Nome de arquivo para filme ou episódio | `lib/core/parser.dart` |
| Capas, sinopses e IMDb | `lib/core/tmdb.dart` |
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

## Testes

`flutter test` roda os testes de nomes de arquivo. Os de integração usam o emulador do Firebase e os servidores de mentira de `tool/lab`, com as variáveis `MS_*` de `lib/core/config.dart`; sem elas, são pulados.
