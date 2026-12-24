#!/bin/bash
# Compila o servidor e monta o pacote em servidor/saida.
# Precisa do Dart, curl, git, make e musl-tools, em Linux de 64 bits.
set -euo pipefail
cd "$(dirname "$0")"
v=$(sed -n 's/^version: //p' pubspec.yaml)
grep -q "const version = '$v'" bin/servidor.dart || { echo "Versão diferente em bin/servidor.dart" >&2; exit 1; }
rm -rf saida
mkdir -p saida/meu-streaming-servidor
dart pub get >/dev/null
dart compile exe bin/servidor.dart -o saida/meu-streaming-servidor/servidor
install -m 755 instalar.sh atualizar.sh meu-streaming saida/meu-streaming-servidor/
# Acesso por SSH para o Puppy, que não traz um. Estático, para não depender dele.
dropbear=DROPBEAR_2026.95
git clone -q --depth 1 --branch $dropbear https://github.com/mkj/dropbear saida/dropbear
[ "$(git -C saida/dropbear rev-parse HEAD)" = c83774d6d8271172def0d430af521b4605133e0d ] || { echo "O código do dropbear mudou" >&2; exit 1; }
(
  cd saida/dropbear
  echo '#define DEFAULT_ROOT_PATH "/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"' > localoptions.h
  CC=musl-gcc ./configure --enable-static --disable-zlib --disable-lastlog --disable-utmp --disable-utmpx --disable-wtmp --disable-wtmpx >/dev/null
  make -s PROGRAMS=dropbear -j"$(nproc)" >/dev/null 2>&1
)
# Tela do notebook no navegador: Xvnc do TigerVNC e noVNC, os dois prontos.
curl -fsSL -o saida/tigervnc.tgz https://sourceforge.net/projects/tigervnc/files/stable/1.16.2/tigervnc-1.16.2.x86_64.tar.gz/download
echo '5b70c84baefc09a030cfc78315c34ccb55b2a0dde4092b7da67a1962c5f0dea6  saida/tigervnc.tgz' | sha256sum -c --quiet
tar -xzf saida/tigervnc.tgz -C saida
git clone -q --depth 1 --branch v1.7.0 https://github.com/novnc/noVNC saida/novnc
[ "$(git -C saida/novnc rev-parse HEAD)" = 63107bd06d9e1f6136ff21aeda8cd62cbf0d433e ] || { echo "O código do noVNC mudou" >&2; exit 1; }
install -d saida/meu-streaming-servidor/puppy
p=saida/meu-streaming-servidor/puppy
install -m 755 puppy/{instalar.sh,iniciar.sh,area.sh,no-puppy,meu-streaming} saida/tigervnc-1.16.2.x86_64/usr/bin/Xvnc $p/
cp -r puppy/tela saida/novnc/{core,vendor} $p/
mv $p/core $p/vendor $p/tela/
install -m 755 saida/dropbear/dropbear saida/meu-streaming-servidor/puppy/
install -d $p/licencas
cp saida/dropbear/LICENSE $p/licencas/dropbear.txt
cp saida/novnc/LICENSE.txt $p/licencas/novnc.txt
cp saida/tigervnc-1.16.2.x86_64/usr/share/doc/tigervnc/LICENCE.TXT $p/licencas/tigervnc.txt
cat > $p/licencas/LEIA-ME.txt <<'FIM'
Programas de outros autores neste pacote, sem alterações, e onde está o código deles:
dropbear 2026.95: https://github.com/mkj/dropbear/tree/DROPBEAR_2026.95
noVNC 1.7.0: https://github.com/novnc/noVNC/tree/v1.7.0
TigerVNC 1.16.2 (Xvnc): https://github.com/TigerVNC/tigervnc/tree/v1.16.2
FIM
rm -rf saida/dropbear saida/novnc saida/tigervnc*
install -m 644 meu-streaming.service saida/meu-streaming-servidor/
tar -C saida --owner=0 --group=0 -czf "saida/MeuStreaming-Servidor-Linux-$v.tar.gz" meu-streaming-servidor
ls -lh saida/*.tar.gz
