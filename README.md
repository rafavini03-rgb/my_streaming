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
| Servidor para Linux, sem telas | `servidor/` |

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

## Servidor para Linux

`servidor/` é um programa à parte, em Dart puro, que usa os arquivos de `lib/core` que não dependem do Flutter (`local_server`, `sync`, `firebase`, `tmdb`, `parser`, `models`, `config`, `drive`). Não importe Flutter neles. Ele registra o computador em `servers/{id}` como o app do Windows faz, então o app não precisa de mudança.

`servidor/empacotar.sh` compila e monta o `.tar.gz` em `servidor/saida`. No Linux de destino, `./instalar.sh` como administrador instala e também atualiza.

| | Debian e Ubuntu | BookwormPup64 |
| --- | --- | --- |
| Instalador | `servidor/instalar.sh` | `servidor/puppy/instalar.sh`, chamado pelo primeiro |
| Quem mantém ligado | systemd | `servidor/puppy/iniciar.sh`, chamado por `/etc/init.d/zz-meu-streaming` |
| Tudo fica em | `/opt`, `/etc/meu-streaming.conf`, `/var/lib/meu-streaming` | `/mnt/home/meu-streaming` e `/mnt/home/Filmes` |
| Controle pelo PC | o SSH do sistema | SSH (dropbear) e a tela no navegador, porta 8788 (`bin/tela.dart`, Xvnc e noVNC) |

O Puppy sem sessão salva esquece tudo ao desligar. Por isso o instalador cria uma camada `ydrv_*.sfs` ao lado do sistema, só com o arquivo que liga o servidor.

**Publicar:** suba `version` em `servidor/pubspec.yaml` e em `servidor/bin/servidor.dart` e envie para `main`, ou rode o workflow à mão. O pacote vai para a Release `my-streaming-servidor-VERSÃO` do Addes Launcher, com um `.sha256`. `meu-streaming atualizar` baixa de lá, e `meu-streaming versao` mostra a instalada.

## Testes

`flutter test` roda os testes de nomes de arquivo. Os de integração usam o emulador do Firebase e os servidores de mentira de `tool/lab`, com as variáveis `MS_*` de `lib/core/config.dart`; sem elas, são pulados. Os do servidor (`test/servidor_test.dart`) precisam também de `MS_SERVIDOR`, com o caminho do programa compilado. Os dois usam o mesmo emulador, então rode com `-j 1`.

## Login com Google

O app abre no navegador uma página servida por ele mesmo em `localhost` (`lib/core/google_login.dart`). A página usa o SDK do Firebase, já embutido em `assets/entrar.js`. Para gerar de novo, a partir de `tool/google_login/entrar.js`:

    npm i firebase@12 esbuild
    npx esbuild entrar.js --bundle --minify --format=iife --target=es2020 --legal-comments=eof --outfile=entrar.min.js

e copie o resultado para `assets/entrar.js`. No Firebase, só é preciso ativar o provedor Google.
