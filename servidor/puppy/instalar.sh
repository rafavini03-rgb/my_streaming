#!/bin/bash
# Instala o servidor do Meu Streaming em um Puppy Linux de 64 bits (BookwormPup64).
# Tudo fica em /mnt/home, que é o disco de verdade: o resto do Puppy vive na
# memória. Pode ser rodado de novo para atualizar.
set -euo pipefail
cd "$(dirname "$0")"

erro() { echo "Erro: $*" >&2; exit 1; }
[ "$(id -u)" = 0 ] || erro "abra o terminal normal do Puppy, que já é o do administrador."
[ "$(uname -m)" = x86_64 ] || erro "este servidor precisa de um Puppy de 64 bits."
for c in smbd smbpasswd pdbedit runuser useradd usermod openssl iptables mksquashfs mke2fs e2fsck mountpoint; do
  command -v $c >/dev/null || erro "este Puppy não tem o programa $c. O servidor foi feito para o BookwormPup64."
done
# shellcheck disable=SC1091
. /etc/rc.d/PUPSTATE
# shellcheck disable=SC1091
. /etc/DISTRO_SPECS
base=/mnt/home/meu-streaming filmes=/mnt/home/Filmes
./no-puppy montar || erro "não encontrei o disco de onde o Puppy iniciou."
tipo=$(stat -f -c %T /mnt/home/)
case $tipo in tmpfs|ramfs|isofs|squashfs|overlayfs) erro "o Puppy está rodando sem um disco para gravar ($tipo)." ;; esac

teste=/mnt/home/.teste-do-meu-streaming
touch "$teste" 2>/dev/null || erro "o disco está aberto só para leitura ($tipo). Se ele tem Windows, ligue o Windows e desligue por completo, sem hibernar."
rm -f "$teste"
livre=$(df -Pm /mnt/home/ | awk 'NR == 2 { print $4 }')
[ "${livre:-0}" -ge 200 ] || erro "o disco só tem ${livre:-0} MB livres, e o servidor precisa de 200 MB."

echo "1/4 Copiando o servidor para o disco"
mkdir -p "$base/dados" "$base/privado" "$filmes"
# Primeiro a cópia, que demora; depois a troca, que é rápida. O programa vai por
# último: se algo parar no meio, a versão continua a antiga e atualizar repete.
novo=$base/novo
rm -rf "$novo"
mkdir "$novo"
install -m 755 ../servidor iniciar.sh meu-streaming area.sh dropbear Xvnc ../atualizar.sh "$novo/"
cp -r tela "$novo/tela"
chmod -R a+rX "$novo/tela"
sync
jatinha=
[ ! -x "$base/iniciar.sh" ] || { jatinha=1; ./iniciar.sh trocar; }
rm -rf "$base/tela"
for f in tela area.sh dropbear Xvnc atualizar.sh meu-streaming iniciar.sh servidor; do
  mv -f "$novo/$f" "$base/$f"
done
rmdir "$novo"
[ -e "$base/pastas.conf" ] || printf '# Pastas com filmes e séries, uma por linha.\n%s\n' "$filmes" > "$base/pastas.conf"

"$base/iniciar.sh" discos

echo "2/4 Ligando o servidor junto com o Puppy"
sistema() { # $1: raiz onde os arquivos entram
  mkdir -p "$1/etc/init.d" "$1/usr/local/bin"
  # zz: depois do firewall do Puppy.
  install -m 755 no-puppy "$1/etc/init.d/zz-meu-streaming"
  printf '#!/bin/sh\nexec %s/meu-streaming "$@"\n' "$base" > "$1/usr/local/bin/meu-streaming"
  chmod 755 "$1/usr/local/bin/meu-streaming"
}
sistema ""
case $PUPMODE in
  5) # Sem arquivo de sessão, o Puppy esquece tudo ao desligar. Ele carrega
     # sozinho uma camada extra com este nome, ao lado do sistema.
     camada="/mnt/home${PSUBDIR:-}/${DISTRO_YDRVSFS:?}"
     marca="$base/privado/camada"
     if [ -e "$camada" ] && [ ! -e "$marca" ]; then
       erro "já existe $camada, que não é deste servidor. Reinicie o Puppy, aceite salvar a sessão e rode de novo."
     fi
     t=$(mktemp -d)
     sistema "$t"
     chmod 755 "$t"
     mksquashfs "$t" "$camada.novo" -noappend -all-root >/dev/null
     mv -f "$camada.novo" "$camada"
     touch "$marca"
     rm -rf "$t" ;;
  13|77) save2flash >/dev/null 2>&1 || erro "o Puppy não conseguiu salvar a sessão. Clique em Save na área de trabalho e rode de novo." ;;
esac

echo "3/4 Criando a pasta Filmes e o acesso pelo PC"
"$base/iniciar.sh" preparar
"$base/iniciar.sh" testar
if [ ! -s "$base/privado/senha" ] || [ ! -s "$base/dados/tela.json" ]; then
  echo "Crie uma senha para usar o notebook pelo seu PC. Ela abre a pasta Filmes e o controle."
  while true; do
    read -rsp "Senha nova (não aparece enquanto você digita): " s1; echo
    read -rsp "Repita a senha: " s2; echo
    if [ -n "$s1" ] && [ "$s1" = "$s2" ]; then break; fi
    echo "As senhas não são iguais. Tente de novo."
  done
  printf '%s\n%s\n' "$s1" "$s2" | smbpasswd -c "$base/privado/smb.conf" -s -a filmes >/dev/null || erro "não consegui criar a senha da pasta Filmes."
  printf '%s\n' "$s1" | runuser -u filmes -- env MS_DATA="$base/dados" "$base/servidor" senha-tela
  # O dropbear não conhece o formato que o Debian usa por padrão.
  (umask 077; printf '%s\n' "$s1" | openssl passwd -6 -stdin > "$base/privado/senha")
  "$base/iniciar.sh" preparar
fi

echo "4/4 Ligando o servidor"
"$base/iniciar.sh" start
if ! grep -q refreshToken "$base/dados/conta.json" 2>/dev/null; then
  until "$base/meu-streaming" entrar; do
    read -rp "Tentar de novo? [S/n] " r || break
    case $r in [nN]*) break ;; esac
  done
fi
sync

ip=$(ip -4 route get 1.1.1.1 2>/dev/null | grep -oP 'src \K\S+' || true)
echo
echo "Instalado. Anote o endereço do notebook: ${ip:-sem rede}"
echo
echo "Para colocar filmes, abra no Explorador de Arquivos do Windows (usuário: filmes):"
echo "  \\\\${ip:-ENDEREÇO}\\Filmes"
echo "Para ver a tela do notebook, abra no navegador do PC (usuário: root):"
echo "  http://${ip:-ENDEREÇO}:8788"
echo "Para usar só o terminal, abra o PowerShell e digite: ssh root@${ip:-ENDEREÇO}"
[ "$tipo" != msdos ] || echo "Atenção: este disco é FAT32, que só aceita arquivos de até 4 GB cada."
echo "A senha é a mesma em todos. Para ver se está tudo certo, rode: meu-streaming status"
echo "Para assistir fora de casa, rode: meu-streaming fora"
[ -z "$jatinha" ] || echo "Para a tela no navegador também ficar atualizada, rode: meu-streaming reiniciar"
