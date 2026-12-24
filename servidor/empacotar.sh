#!/bin/bash
# Compila o servidor e monta o pacote em servidor/saida. Precisa do Dart, em Linux de 64 bits.
set -euo pipefail
cd "$(dirname "$0")"
v=$(sed -n 's/^version: //p' pubspec.yaml)
grep -q "const version = '$v'" bin/servidor.dart || { echo "Versão diferente em bin/servidor.dart" >&2; exit 1; }
rm -rf saida
mkdir -p saida/meu-streaming-servidor
dart pub get >/dev/null
dart compile exe bin/servidor.dart -o saida/meu-streaming-servidor/servidor
install -m 755 instalar.sh meu-streaming saida/meu-streaming-servidor/
install -m 644 meu-streaming.service saida/meu-streaming-servidor/
tar -C saida --owner=0 --group=0 -czf "saida/MeuStreaming-Servidor-Linux-$v.tar.gz" meu-streaming-servidor
ls -lh saida/*.tar.gz
