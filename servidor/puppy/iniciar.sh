#!/bin/sh
# Mantém o servidor ligado no Puppy, que não tem systemd.
# Chamado por /etc/init.d/zz-meu-streaming com start e stop.
base=/mnt/home/meu-streaming
dados=$base/dados
priv=$base/privado # só o administrador lê
run=/run/meu-streaming

# Refeito a cada início, porque o Puppy pode não ter salvo a sessão.
preparar() {
  mkdir -p "$run" "$priv/samba" /mnt/home/Filmes
  id filmes >/dev/null 2>&1 || useradd -r -M -d / -s /usr/sbin/nologin filmes
  chown filmes: "$dados" /mnt/home/Filmes 2>/dev/null # sem efeito em NTFS e FAT
  chmod 700 "$priv" 2>/dev/null
  mkdir -p "$priv/ssh" # a chave do SSH continua a mesma depois de reiniciar
  [ -e /etc/dropbear ] || ln -s "$priv/ssh" /etc/dropbear
  # A mesma senha da pasta Filmes serve para controlar o notebook pelo PC.
  [ ! -s "$priv/senha" ] || usermod -p "$(cat "$priv/senha")" root
  grep -qs '^DISABLE_SUSPEND=y' /etc/acpi/acpi.conf || echo 'DISABLE_SUSPEND=y' >> /etc/acpi/acpi.conf
  # Só a rede de casa abre a pasta; pelo Tailscale, só os vídeos do app.
  cat > "$priv/smb.conf" <<FIM
[global]
   workgroup = WORKGROUP
   server string = Meu Streaming
   security = user
   map to guest = never
   load printers = no
   printcap name = /dev/null
   disable spoolss = yes
   passdb backend = tdbsam:$priv/samba/passdb.tdb
   private dir = $priv/samba
   state directory = $priv/samba
   cache directory = $run
   lock directory = $run
   pid directory = $run
   ncalrpc dir = $run/ncalrpc
   log file = $run/samba.log
   max log size = 500
   hosts allow = 127. 10. 192.168. 172.16.0.0/12
   hosts deny = ALL
[Filmes]
   comment = Filmes e séries do Meu Streaming
   path = /mnt/home/Filmes
   valid users = filmes
   read only = no
   create mask = 0664
   directory mask = 0775
FIM
}

abrir() { # o firewall do Puppy fecha tudo, e volta a fechar quando é refeito
  iptables -C INPUT "$@" -j ACCEPT 2>/dev/null || iptables -I INPUT "$@" -j ACCEPT
}

vivo() { [ -s "$run/$1.pid" ] && kill -0 "$(cat "$run/$1.pid")" 2>/dev/null; }

vigiar() {
  while true; do
    abrir -p tcp --dport 8787
    # Quem recebe o convite do Tailscale só alcança os vídeos.
    iptables -t mangle -C PREROUTING -i tailscale0 -p tcp --syn ! --dport 8787 -j DROP 2>/dev/null ||
      iptables -t mangle -I PREROUTING -i tailscale0 -p tcp --syn ! --dport 8787 -j DROP
    for rede in 10.0.0.0/8 192.168.0.0/16 172.16.0.0/12; do
      abrir -p tcp --dport 445 -s $rede
      abrir -p tcp --dport 22 -s $rede
      abrir -p tcp --dport 8788 -s $rede
    done
    if [ -x "$base/tailscale/tailscaled" ] && ! vivo tailscaled; then
      modprobe tun 2>/dev/null
      "$base/tailscale/tailscaled" --statedir="$priv/tailscale" --socket="$run/tailscaled.sock" >"$run/tailscaled.log" 2>&1 &
      echo $! > "$run/tailscaled.pid"
    fi
    # Sem senha criada, o acesso pelo PC não liga: a senha padrão do Puppy é conhecida.
    if [ -s "$priv/senha" ] && ! vivo ssh; then
      "$base/dropbear" -R -p 22 -P "$run/ssh.pid" 2>>"$run/ssh.log"
    fi
    if [ -s "$dados/tela.json" ]; then
      if ! vivo area; then
        "$base/area.sh" "$base" "$run/tela.sock" >"$run/area.log" 2>&1 &
        echo $! > "$run/area.pid"
      fi
      if ! vivo tela; then
        runuser -u filmes -- env MS_DATA="$dados" "$base/servidor" tela "$base/tela" "$run/tela.sock" >"$run/tela.log" 2>&1 &
        echo $! > "$run/tela.pid"
      fi
    fi
    vivo smbd || smbd -D -s "$priv/smb.conf"
    if [ ! -e "$run/pausa" ] && ! vivo servidor; then
      runuser -u filmes -- env MS_DATA="$dados" MS_CONF="$base/pastas.conf" "$base/servidor" servir >>"$run/servidor.log" 2>&1 &
      echo $! > "$run/servidor.pid"
    fi
    sleep 10
  done
}

parar() { # $1: um dos processos
  vivo "$1" || return 0
  p=$(cat "$run/$1.pid")
  pkill -P "$p" 2>/dev/null
  kill "$p" 2>/dev/null
  rm -f "$run/$1.pid"
}

case $1 in
  start)
    preparar
    vivo vigia && exit 0
    cd / || exit 1
    "$0" vigiar </dev/null >"$run/vigia.log" 2>&1 &
    echo $! > "$run/vigia.pid" ;;
  vigiar) vigiar ;;
  preparar) preparar ;;
  stop)
    # O Puppy pergunta na tela se salva a sessão, e ninguém está olhando. O
    # servidor não precisa disso: tudo dele já está no disco.
    [ -e /tmp/shutdownconfig_results ] || : > /tmp/shutdownconfig_results
    [ -e /tmp/session_ramdisk_result ] || echo RAMDISK_SAVE_SESSION=y > /tmp/session_ramdisk_result
    exec "$0" parar ;;
  parar) for x in vigia servidor smbd ssh tela area tailscaled; do parar $x; done ;;
  # Numa atualização, o SSH e a tela continuam: ela pode ter sido pedida por eles.
  trocar) for x in vigia servidor tela; do parar $x; done ;;
  pausar) touch "$run/pausa"; parar servidor ;;
  continuar) rm -f "$run/pausa" ;;
esac
exit 0
