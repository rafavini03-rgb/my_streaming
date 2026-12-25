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

## Organização dos arquivos

- **Versões do mesmo filme** viram um título só. A resolução vem do Drive ou do cabeçalho do arquivo (`lib/core/versions.dart`); IMAX, HDR, dublado etc. vêm do nome do arquivo ou da pasta.
- **Infantil** e **Shows** têm abas próprias: basta uma pasta com esse nome, em qualquer nível.
- **Shows** que o TMDB não conhece ganham a foto e a biografia do artista, do TheAudioDB e do Deezer (`lib/core/music.dart`).

## Lançar uma versão

Suba `version` em `pubspec.yaml` (o número depois do `+` também) e envie para `main`. O GitHub compila e publica nas Releases deste repositório, de onde o Addes Launcher baixa. Sem subir a versão, nada novo é publicado.

| Release | Arquivo | O que é |
| --- | --- | --- |
| `vX`, "Meu Streaming vX" | `MeuStreaming-Windows-X.zip` | App para Windows |
| | `MeuStreaming-X.apk` | App para Android |
| | `MeuStreaming-Linux-X.tar.gz` | Nome reservado para um app com telas para Linux, que ainda não existe |
| `servidor-vX`, "Meu Streaming Servidor vX" | `MeuStreaming-Servidor-Linux-X.tar.gz` e `.sha256` | Servidor para Linux, sem telas |

O launcher e o `meu-streaming atualizar` leem as Releases sem token, então só as enxergam com o repositório público.

Segredos usados, em Settings > Secrets and variables > Actions:

| Nome | Conteúdo |
| --- | --- |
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

Em FAT, exFAT e NTFS os arquivos não guardam dono nem permissão. Ali, `iniciar.sh` monta `dados.img`, um arquivo ext4 de 64 MB, por cima de `dados` e `privado`, e o Samba grava na pasta Filmes como administrador se o usuário `filmes` não puder. FAT32 não aceita arquivos de 4 GB ou mais.

**Fora de casa (só no Puppy):** `meu-streaming fora` instala o Tailscale no notebook e abre a porta 8787, só a dos vídeos, pelo Tailscale Funnel. Quem assiste não instala nada: `iniciar.sh` guarda o endereço público em `/run/meu-streaming/fora.txt` e o servidor o anuncia em `servers/{id}.urls`, junto com o de casa. Cada vídeo exige o `token` de `servers/{id}`, que só contas liberadas leem. Quando uma conta sai de `members`, o servidor troca o token em até 5 minutos, e o antigo vale por mais 6 horas para não cortar um filme no meio. `meu-streaming medir` mede a velocidade desse caminho, e `meu-streaming fora desligar` fecha o acesso.

**Publicar:** suba `version` em `servidor/pubspec.yaml` e em `servidor/bin/servidor.dart` e envie para `main`, ou rode o workflow à mão marcando "Publicar". O pacote vai para a Release `servidor-vVERSÃO`, com um `.sha256`. `meu-streaming atualizar` baixa de lá, e `meu-streaming versao` mostra a instalada.

## Testes

`flutter test` roda os testes de nomes de arquivo. Os de integração usam o emulador do Firebase e os servidores de mentira de `tool/lab`, com as variáveis `MS_*` de `lib/core/config.dart`; sem elas, são pulados. Os do servidor (`test/servidor_test.dart`) precisam também de `MS_SERVIDOR`, com o caminho do programa compilado. Os dois usam o mesmo emulador, então rode com `-j 1`.

## Login com Google

O app abre no navegador uma página servida por ele mesmo em `localhost` (`lib/core/google_login.dart`). A página usa o SDK do Firebase, já embutido em `assets/entrar.js`. Para gerar de novo, a partir de `tool/google_login/entrar.js`:

    npm i firebase@12 esbuild
    npx esbuild entrar.js --bundle --minify --format=iife --target=es2020 --legal-comments=eof --outfile=entrar.min.js

e copie o resultado para `assets/entrar.js`. No Firebase, só é preciso ativar o provedor Google.
