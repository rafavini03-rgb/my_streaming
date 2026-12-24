#!/bin/bash
# Baixa a versão mais nova do servidor e instala por cima. A conta e os filmes ficam.
set -euo pipefail
api=https://api.github.com/repos/rafavini03-rgb/addes-launcher/releases?per_page=100
url=$(curl -fsSL "$api" | grep -o 'https://[^"]*/MeuStreaming-Servidor-Linux-[0-9.]*\.tar\.gz' | sort -V | tail -1) ||
  { echo "Não encontrei uma versão para baixar. Confira a internet."; exit 1; }
nova=${url##*-}; nova=${nova%.tar.gz}
if [ "$nova" = "${1:-}" ]; then echo "Você já tem a versão mais nova, $nova."; exit 0; fi
echo "Baixando a versão $nova"
t=$(mktemp -d)
trap 'rm -rf "$t"' EXIT
curl -fL# "$url" | tar -xz -C "$t"
"$t/meu-streaming-servidor/instalar.sh"
