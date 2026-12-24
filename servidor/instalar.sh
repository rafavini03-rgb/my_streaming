#!/bin/bash
# Instala o servidor do Meu Streaming em um Debian ou Ubuntu de 64 bits.
# Pode ser rodado de novo para atualizar: a conta e os filmes são mantidos.
set -euo pipefail
cd "$(dirname "$0")"

# O Puppy Linux não tem systemd e guarda os arquivos de outro jeito.
[ ! -e /etc/rc.d/PUPSTATE ] || exec ./puppy/instalar.sh

erro() { echo "Erro: $*" >&2; exit 1; }
[ "$(id -u)" = 0 ] || erro "rode com sudo: sudo ./instalar.sh"
[ "$(uname -m)" = x86_64 ] || erro "este servidor precisa de um processador e um Linux de 64 bits."
command -v apt-get >/dev/null || erro "este instalador é para Debian ou Ubuntu."
[ -x ./servidor ] || erro "falta o arquivo servidor. Extraia o pacote inteiro."

pasta=/srv/filmes
# Quem vai copiar os filmes: a pessoa que chamou o sudo.
pessoa=${SUDO_USER:-}
if [ -z "$pessoa" ] || [ "$pessoa" = root ]; then
  pessoa=$(getent passwd | awk -F: '$3 >= 1000 && $3 < 60000 {print $1; exit}')
fi
[ -n "$pessoa" ] || erro "crie um usuário comum no Linux antes de instalar."

echo "1/5 Instalando os programas necessários"
export DEBIAN_FRONTEND=noninteractive
apt-get update -qq
apt-get install -y -qq samba sudo ca-certificates curl iproute2 >/dev/null

echo "2/5 Instalando o servidor"
id meustreaming >/dev/null 2>&1 || useradd --system --no-create-home --shell /usr/sbin/nologin meustreaming
usermod -aG meustreaming "$pessoa"
install -d -o meustreaming -g meustreaming -m 2775 "$pasta"
install -d -o meustreaming -g meustreaming -m 700 /var/lib/meu-streaming
install -d /opt/meu-streaming
install -m 755 servidor /opt/meu-streaming/servidor.novo
mv -f /opt/meu-streaming/servidor.novo /opt/meu-streaming/servidor
install -m 755 atualizar.sh /opt/meu-streaming/atualizar.sh
install -m 755 meu-streaming /usr/local/bin/meu-streaming
install -m 644 meu-streaming.service /etc/systemd/system/meu-streaming.service
if [ ! -e /etc/meu-streaming.conf ]; then
  printf '# Pastas com filmes e séries, uma por linha.\n%s\n' "$pasta" > /etc/meu-streaming.conf
fi

echo "3/5 Mantendo o notebook ligado, mesmo com a tampa fechada"
install -d /etc/systemd/logind.conf.d
cat > /etc/systemd/logind.conf.d/meu-streaming.conf <<'FIM'
[Login]
HandleLidSwitch=ignore
HandleLidSwitchExternalPower=ignore
HandleLidSwitchDocked=ignore
IdleAction=ignore
FIM
systemctl mask --quiet sleep.target suspend.target hibernate.target hybrid-sleep.target
systemctl kill -s HUP systemd-logind 2>/dev/null || true

echo "4/5 Criando a pasta Filmes na rede de casa"
# Só a rede de casa abre a pasta. Quem entra pelo Tailscale recebe os vídeos
# pelo app, sem alcançar os arquivos.
cat > /etc/samba/meu-streaming.conf <<FIM
[Filmes]
   comment = Filmes e séries do Meu Streaming
   path = $pasta
   valid users = $pessoa
   read only = no
   force user = meustreaming
   force group = meustreaming
   create mask = 0664
   directory mask = 2775
   hosts allow = 127. 10. 192.168. 172.16.0.0/12
   hosts deny = ALL
FIM
grep -q 'meu-streaming.conf' /etc/samba/smb.conf ||
  printf '\ninclude = /etc/samba/meu-streaming.conf\n' >> /etc/samba/smb.conf
if ! pdbedit -L -u "$pessoa" >/dev/null 2>&1; then
  echo "Crie uma senha para abrir a pasta Filmes pelo Windows (usuário: $pessoa)."
  while true; do
    read -rsp "Senha nova (não aparece enquanto você digita): " s1; echo
    read -rsp "Repita a senha: " s2; echo
    if [ -n "$s1" ] && [ "$s1" = "$s2" ]; then break; fi
    echo "As senhas não são iguais. Tente de novo."
  done
  printf '%s\n%s\n' "$s1" "$s2" | smbpasswd -s -a "$pessoa" >/dev/null
fi
systemctl enable --quiet smbd
systemctl restart smbd

echo "5/5 Ligando o servidor"
systemctl daemon-reload
systemctl enable --quiet meu-streaming
systemctl restart meu-streaming
if ! grep -q refreshToken /var/lib/meu-streaming/conta.json 2>/dev/null; then
  until meu-streaming entrar; do
    read -rp "Tentar de novo? [S/n] " r || break
    case $r in [nN]*) break ;; esac
  done
fi

ip=$(ip -4 route get 1.1.1.1 2>/dev/null | grep -oP 'src \K\S+' || true)
echo
echo "Instalado. No Windows, abra o Explorador de Arquivos e digite na barra de endereço:"
echo "  \\\\${ip:-IP-DO-NOTEBOOK}\\Filmes"
echo "Usuário: $pessoa. Os filmes copiados para lá aparecem no app em poucos minutos."
echo "Para ver se está tudo certo, rode: meu-streaming status"
