#!/bin/sh
# Mantém o servidor ligado no Puppy, que não tem systemd.
# Chamado por /etc/init.d/zz-meu-streaming com start e stop.
base=/mnt/home/meu-streaming
dados=$base/dados
priv=$base/privado # só o administrador lê
filmes=/mnt/home/Filmes
img=$base/dados.img
run=/run/meu-streaming

erro() { echo "Erro: $*" >&2; return 1; }
como_filmes() { runuser -u filmes -- "$@" 2>/dev/null; }

soltar() { umount-FULL "$@" 2>/dev/null || umount "$@" 2>/dev/null; }

# FAT, exFAT e NTFS não guardam de quem é cada arquivo: ou só o administrador
# grava, ou todos leem tudo, até a senha. Neles, os dados do servidor ficam em
# um arquivo ext4, montado por cima das pastas de sempre.
discos() {
  mkdir -p "$run"
  id filmes >/dev/null 2>&1 || useradd -r -M -d / -s /usr/sbin/nologin filmes
  mountpoint -q "$priv" && return 0
  mkdir -p "$dados" "$priv" 2>/dev/null || { erro "não consigo gravar em $base."; return 1; }
  if [ ! -e "$img" ]; then
    chown filmes: "$dados" 2>/dev/null
    chmod 700 "$priv" 2>/dev/null
    if como_filmes touch "$dados/.teste" && ! como_filmes ls "$priv" >/dev/null; then
      rm -f "$dados/.teste"
      return 0
    fi
    rm -f "$dados/.teste"
    criar_img || { erro "não consegui criar $img. Veja se há 100 MB livres no disco."; return 1; }
  fi
  mkdir -p "$run/disco"
  if ! mountpoint -q "$run/disco"; then
    # Conserta o que uma queda de energia tenha deixado pela metade.
    e2fsck -p "$img" >"$run/disco.log" 2>&1
    [ $? -lt 4 ] || e2fsck -y "$img" >>"$run/disco.log" 2>&1
    mount -t ext4 -o loop,noatime "$img" "$run/disco" || { erro "não consegui abrir $img."; return 1; }
  fi
  mountpoint -q "$dados" || mount --bind "$run/disco/dados" "$dados" || return 1
  mount --bind "$run/disco/privado" "$priv"
}

# O nome final só aparece com tudo copiado, para poder parar no meio e repetir.
criar_img() {
  n=$img.novo m=$run/novo
  mkdir -p "$m"
  mountpoint -q "$m" && soltar "$m"
  rm -f "$n"
  dd if=/dev/zero of="$n" bs=1M count=64 2>/dev/null &&
    mke2fs -q -F -t ext4 -m 0 "$n" &&
    mount -t ext4 -o loop "$n" "$m" || { rm -f "$n"; return 1; }
  mkdir "$m/dados" "$m/privado" &&
    cp -a "$dados/." "$m/dados/" && cp -a "$priv/." "$m/privado/" &&
    chown -R filmes: "$m/dados" && chmod -R go-rwx "$m/dados" "$m/privado"
  r=$?
  sync
  soltar "$m" && [ $r = 0 ] || return 1
  mv "$n" "$img" || return 1
  sync
  rm -rf "${dados:?}"/* "${priv:?}"/*
}

# Usado pelo instalador antes de pedir a senha.
testar() {
  t=.teste-de-gravacao
  como_filmes touch "$dados/$t" || { erro "o servidor não consegue gravar em $dados."; return 1; }
  touch "$priv/$t" 2>/dev/null || { erro "não consigo gravar em $priv."; return 1; }
  touch "$filmes/$t" 2>/dev/null || { erro "não consigo gravar em $filmes."; return 1; }
  como_filmes cat "$filmes/$t" || { erro "o servidor não consegue ler $filmes."; return 1; }
  rm -f "$dados/$t" "$priv/$t" "$filmes/$t"
}

# Refeito a cada início, porque o Puppy pode não ter salvo a sessão.
preparar() {
  discos || return 1
  mkdir -p "$priv/samba" "$filmes"
  chown filmes: "$dados" "$filmes" 2>/dev/null
  chmod 700 "$priv"
  # Em FAT e exFAT só o administrador grava. O login continua sendo o de filmes.
  gravador=filmes
  como_filmes touch "$filmes/.teste" || gravador=root
  rm -f "$filmes/.teste" 2>/dev/null
  # Com o tipo certo, o Windows avisa antes de copiar que passa de 4 GB.
  disco=NTFS
  [ "$(stat -f -c %T "$filmes")" != msdos ] || disco=FAT32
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
   path = $filmes
   valid users = filmes
   force user = $gravador
   fstype = $disco
   read only = no
   create mask = 0664
   directory mask = 0775
FIM
}

abrir() { # o firewall do Puppy fecha tudo, e volta a fechar quando é refeito
  iptables -C INPUT "$@" -j ACCEPT 2>/dev/null || iptables -I INPUT "$@" -j ACCEPT
}

# Com sessão salva, /run continua no disco depois de uma queda de energia. O
# número guardado pode então ser de outro programa, por isso o nome é conferido.
vivo() {
  [ -s "$run/$1.pid" ] || return 1
  case $1 in
    vigia) nome=vigiar ;;
    servidor) nome=servir ;;
    ssh) nome=dropbear ;;
    tela) nome=tela.sock ;;
    area) nome=area.sh ;;
    *) nome=$1 ;;
  esac
  grep -qs -- "$nome" "/proc/$(cat "$run/$1.pid")/cmdline"
}

# Guarda o endereço público dos vídeos, que o servidor anuncia para o app. Ele
# muda se o notebook trocar de nome no Tailscale.
endereco() {
  ts="$base/tailscale/tailscale --socket=$run/tailscaled.sock"
  estado=$($ts status --json --peers=false 2>/dev/null) || return 0
  publico=$($ts funnel status --json 2>/dev/null) || return 0
  url=
  if echo "$publico" | grep -q '"AllowFunnel"'; then
    nome=$(echo "$estado" | sed -n 's/^ *"DNSName": "\(.*\)\.",*$/\1/p' | head -1)
    url=${nome:+https://$nome}
  fi
  [ "$url" = "$(cat "$run/fora.txt" 2>/dev/null)" ] || echo "$url" > "$run/fora.txt"
}

vigiar() {
  volta=0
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
      runuser -u filmes -- env MS_DATA="$dados" MS_CONF="$base/pastas.conf" MS_PORTA=8787 MS_FORA="$run/fora.txt" "$base/servidor" servir >>"$run/servidor.log" 2>&1 &
      echo $! > "$run/servidor.pid"
    fi
    [ $((volta % 30)) != 3 ] || endereco
    volta=$((volta + 1))
    sleep 10
  done
}

parar() { # $1: um dos processos
  vivo "$1" || return 0
  p=$(cat "$run/$1.pid")
  # Os filhos do vigia param um a um. A tela fica: a atualização pode vir dela.
  [ "$1" = vigia ] || pkill -P "$p" 2>/dev/null
  kill "$p" 2>/dev/null
  rm -f "$run/$1.pid"
}

case $1 in
  start)
    preparar || exit 1
    vivo vigia && exit 0
    rm -f "$run/pausa" # sobra de um comando interrompido
    cd / || exit 1
    # setsid: sem ele, fechar a janela do instalador desligaria o servidor.
    setsid "$0" vigiar </dev/null >"$run/vigia.log" 2>&1 &
    echo $! > "$run/vigia.pid" ;;
  vigiar)
    echo $$ > "$run/vigia.pid"
    vigiar ;;
  endereco) endereco ;;
  ligado) vivo vigia && echo sim ;;
  preparar) preparar || exit 1 ;;
  discos) discos || exit 1 ;;
  testar) testar || exit 1 ;;
  stop)
    # O Puppy pergunta na tela se salva a sessão, e ninguém está olhando. O
    # servidor não precisa disso: tudo dele já está no disco.
    [ -e /tmp/shutdownconfig_results ] || : > /tmp/shutdownconfig_results
    [ -e /tmp/session_ramdisk_result ] || echo RAMDISK_SAVE_SESSION=y > /tmp/session_ramdisk_result
    exec "$0" parar ;;
  parar)
    for x in vigia servidor smbd ssh tela area tailscaled; do parar $x; done
    for d in "$priv" "$dados" "$run/disco"; do
      n=0
      while mountpoint -q "$d" && ! soltar "$d"; do
        n=$((n + 1))
        [ $n -lt 5 ] || { soltar -l "$d"; break; }
        sleep 1
      done
    done
    sync ;;
  # Numa atualização, o SSH e a tela continuam: ela pode ter sido pedida por eles.
  trocar) for x in vigia servidor tela; do parar $x; done ;;
  pausar) touch "$run/pausa"; parar servidor ;;
  continuar) rm -f "$run/pausa" ;;
esac
exit 0
