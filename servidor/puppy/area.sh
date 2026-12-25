#!/bin/sh
# Área de trabalho para usar pelo navegador do PC. É separada da que aparece no
# HDMI, então funciona sem nenhum monitor ligado.
# Uso: area.sh PASTA_DO_SERVIDOR SOQUETE
export HOME=/root DISPLAY=:9
# O sistema liga com LANG=C, e o idioma português pode não estar instalado. Os
# dois trocam os acentos no terminal, então vale o primeiro idioma com UTF-8.
idioma=$(locale -a 2>/dev/null | grep -i 'utf-*8$' | sort | awk '/^pt_BR/ { pt = $0 } { u = $0 } END { print pt ? pt : u }')
export LANG="${idioma:-C.UTF-8}"
unset LC_ALL
export XDG_RUNTIME_DIR=/run/meu-streaming/xdg
mkdir -p "$XDG_RUNTIME_DIR"
chmod 700 "$XDG_RUNTIME_DIR"
cd /root || exit 1
rm -f "$2" /tmp/.X9-lock
export XAUTHORITY=/run/meu-streaming/xauth
rm -f "$XAUTHORITY"
xauth -q add :9 . "$(mcookie)" 2>/dev/null
# Onde o Xvnc acha o desenho em 3D por software. Sem ele, os programas que usam
# OpenGL, como os feitos em Flutter, não abrem.
for d in /usr/lib/x86_64-linux-gnu/dri /usr/lib64/dri /usr/lib/dri; do
  if [ -e "$d/swrast_dri.so" ]; then
    export LIBGL_DRIVERS_PATH="$d"
    break
  fi
done
# Só aceita o soquete, que é do servidor. A senha é conferida por ele.
"$1/Xvnc" :9 -geometry 1280x720 -depth 24 -rfbport -1 -rfbunixpath "$2" -rfbunixmode 0600 \
  -SecurityTypes None -nolisten tcp -auth "$XAUTHORITY" -desktop Notebook &
x=$!
trap 'kill $x 2>/dev/null; exit 0' TERM INT
n=0
until [ -S "$2" ]; do
  n=$((n + 1))
  [ $n -lt 30 ] && kill -0 $x 2>/dev/null || exit 1
  sleep 1
done
chown filmes "$2"
roxfiler -p /root/Choices/ROX-Filer/PuppyPin &
jwm &
wait $x
