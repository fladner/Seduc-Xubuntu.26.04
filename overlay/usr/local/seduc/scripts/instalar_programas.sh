#!/usr/bin/env bash

# Programas do laboratório: parte root da página da Central do Suporte
# (central.d/paginas/programas.sh), chamada via pkexec. A lista e as categorias vêm do
# /usr/local/seduc/programas/catalogo.conf; acrescentar um programa é uma linha lá.
# Baseado no script_programas2.sh dos laboratórios.
# Saída no formato da tarefa da Central (yad --progress): "<porcentagem>" e "# <texto>";
# o detalhe vai para o log.
# Uso: instalar_programas.sh <chave> [chave...]   (root)
#      instalar_programas.sh --listar             (qualquer usuário) uma linha por programa:
#        categoria|chave|nome|descrição|situação   situação: instalado, disponivel,
#                                                  indisponivel (arquivo ainda sem endereço)

set -uo pipefail

SCRIPT_VERSION="1.7-12"

#####################
## VARIABLE GLOBAL ##
#####################
CATALOGO="/usr/local/seduc/programas/catalogo.conf"
LOG="/usr/local/seduc/logs/instalar_programas.log"
RELATORIO="/usr/local/seduc/logs/instalar_programas.relatorio"
APLICATIVOS="/usr/local/share/applications"
# Grupos dados a todos no login (pam_group), para os usuários do AD também
GROUP_CONF="/etc/security/group.conf"
PERFIL_GRUPOS="seduc-grupos"
PERFIL_GRUPOS_ARQ="/usr/share/pam-configs/$PERFIL_GRUPOS"
GRUPOS_ARQ="/usr/local/seduc/programas/grupos"
# Espera o apt do seduc-atualizar.timer terminar
APT_ESPERA=900

# Downloads fora do apt e do snap: endereço e sha256 conferido. Um arquivo trocado no
# servidor não é instalado (a soma não bate): atualize os dois juntos.
BRMODELO_URL="https://www.sis4.com/brModelo/brModelo.jar"
BRMODELO_SHA="2d225ea142395c803b71dd1ef1be63ec48b75029e1bc464cd9074a9112b39954"
BRMODELO_ICONE_URL="https://github.com/chcandido/brModelo/raw/master/src/imagens/logico.png"
BRMODELO_ICONE_SHA="427d22f20250e3b061245905deede2be7fc91a5e8903945aafe882850d03ad56"
XAMPP_URL="https://sourceforge.net/projects/xampp/files/XAMPP%20Linux/8.5.13/xampp-linux-x64-8.5.13-0-installer.run/download"
XAMPP_SHA="549e52357f6f75a5a3e0b167697d5ee6682187fce4f823ff07bcc9f031a52777"
# VisuAlg IDE: o interpretador de Portugol do VisuAlg refeito para Linux (GPL-3);
# o VisuAlg 3 original só existe para Windows
VISUALG_URL="https://github.com/the-spanish-guy/visualgcode/releases/download/v2.0.1/VisuAlg.IDE-2.0.1.AppImage"
VISUALG_SHA="c219b566d34b2b48166b50b3c1489c18132768501852a978fdf903e2c694d449"
# Cisco Packet Tracer 9.0.1: a Cisco só entrega com login; o .deb fica numa release do
# GitHub do projeto. Sem o endereço, o programa aparece como indisponível.
PACKETTRACER_URL="https://github.com/fladner/Seduc-Xubuntu.26.04/releases/download/token/CiscoPacketTracer_901_Ubuntu_64bit.deb"
PACKETTRACER_SHA="3683dd87e779885372ae9a35c1a6e594d12f493e649e7c697408729c1459479b"

###############
## FUNCTIONS ##
###############
# Linhas válidas do catálogo: categoria|chave|nome|descrição|tipo|alvo|grupos
catalogo() {
    [ -r "$CATALOGO" ] || return 0
    awk -F'|' '!/^[[:space:]]*(#|$)/ && NF >= 6 && $2 ~ /^[a-z0-9]+$/' "$CATALOGO"
}

# Campo de uma chave: item <chave> <nº do campo>
item() {
    catalogo | awk -F'|' -v c="$1" -v n="$2" '$2 == c {print $n; exit}'
}

instalado() {
    local CHAVE="$1" TIPO ALVO P
    TIPO=$(item "$CHAVE" 5)
    ALVO=$(item "$CHAVE" 6)
    case "$TIPO" in
        apt)
            for P in $ALVO; do
                dpkg-query -W -f='${db:Status-Abbrev}' "$P" 2>/dev/null | grep -q '^ii' || return 1
            done
            ;;
        snap)
            snap list "${ALVO%% *}" >/dev/null 2>&1 || return 1
            ;;
        arquivo)
            [ -e "$ALVO" ] || return 1
            ;;
        *) return 1 ;;
    esac
}

disponivel() {
    case "$1" in
        packettracer) [ -n "$PACKETTRACER_URL" ] && [ -n "$PACKETTRACER_SHA" ] ;;
        *) return 0 ;;
    esac
}

listar() {
    local CAT CHAVE NOME DESC SIT
    while IFS='|' read -r CAT CHAVE NOME DESC _; do
        if instalado "$CHAVE"; then SIT=instalado
        elif disponivel "$CHAVE"; then SIT=disponivel
        else SIT=indisponivel
        fi
        printf '%s|%s|%s|%s|%s\n' "$CAT" "$CHAVE" "$NOME" "$DESC" "$SIT"
    done < <(catalogo)
}

progresso() { echo "$1" >&3; }
mensagem()  { echo "# $*" >&3; echo ">>> $*"; }
relatorio() { echo "$1|$2" >> "$RELATORIO"; echo "=== $1: $2"; }

# Baixa e confere: baixar <url> <sha256> <destino>
baixar() {
    local URL="$1" SHA="$2" DESTINO="$3"
    curl -fL --retry 3 --connect-timeout 20 -o "$DESTINO" "$URL" || return 1
    if ! echo "$SHA  $DESTINO" | sha256sum -c --status; then
        echo "Soma sha256 diferente da esperada: $URL"
        rm -f "$DESTINO"
        return 1
    fi
}

apt_instalar() {
    DEBIAN_FRONTEND=noninteractive apt-get -o DPkg::Lock::Timeout="$APT_ESPERA" install -y "$@"
}

# Atalho no menu: atalho <arquivo.desktop> <Nome> <Comentário> <Exec> <Ícone> <Categorias>
atalho() {
    mkdir -p "$APLICATIVOS"
    cat > "$APLICATIVOS/$1" <<EOF_ATALHO
[Desktop Entry]
Type=Application
Name=$2
Comment=$3
Exec=$4
Icon=$5
Terminal=false
Categories=$6
EOF_ATALHO
    chmod 644 "$APLICATIVOS/$1"
}

instalar_brmodelo() {
    command -v java >/dev/null 2>&1 || apt_instalar default-jre || return 1
    mkdir -p /opt/brModelo
    baixar "$BRMODELO_URL" "$BRMODELO_SHA" "$TMP/brModelo.jar" || return 1
    baixar "$BRMODELO_ICONE_URL" "$BRMODELO_ICONE_SHA" "$TMP/logico.png" || return 1
    install -m 644 "$TMP/logico.png" /opt/brModelo/logico.png
    install -m 644 "$TMP/brModelo.jar" /opt/brModelo/brModelo.jar
    atalho brmodelo.desktop "brModelo" "Modelagem de banco de dados (MER)" \
        "java -jar /opt/brModelo/brModelo.jar" /opt/brModelo/logico.png "Development;Education;"
}

instalar_visualg() {
    local OFF
    baixar "$VISUALG_URL" "$VISUALG_SHA" "$TMP/visualg.AppImage" || return 1
    # Sem FUSE: o AppImage é um ELF seguido de um squashfs, aberto pelo unsquashfs
    OFF=$(python3 -c "
import struct, sys
b = open(sys.argv[1], 'rb').read(64)
print(struct.unpack('<Q', b[0x28:0x30])[0] + struct.unpack('<H', b[0x3A:0x3C])[0] * struct.unpack('<H', b[0x3C:0x3E])[0])
" "$TMP/visualg.AppImage") || return 1
    rm -rf /opt/visualg-ide.novo
    unsquashfs -q -n -o "$OFF" -d /opt/visualg-ide.novo "$TMP/visualg.AppImage" >/dev/null || return 1
    rm -rf /opt/visualg-ide
    mv /opt/visualg-ide.novo /opt/visualg-ide
    chmod -R go-w /opt/visualg-ide
    # Sandbox do Electron (Chromium): o chrome-sandbox precisa ser setuid root
    chown root:root /opt/visualg-ide/chrome-sandbox && chmod 4755 /opt/visualg-ide/chrome-sandbox
    atalho visualg.desktop "VisuAlg" "Algoritmos em português estruturado (Portugol)" \
        "/opt/visualg-ide/visualg-ide %U" \
        "$(ls /opt/visualg-ide/usr/share/icons/hicolor/*/apps/visualg-ide.png 2>/dev/null | tail -1)" \
        "Development;Education;"
}

instalar_xampp() {
    baixar "$XAMPP_URL" "$XAMPP_SHA" "$TMP/xampp.run" || return 1
    chmod 700 "$TMP/xampp.run"
    env -i HOME=/root PATH=/usr/sbin:/usr/bin:/sbin:/bin "$TMP/xampp.run" --mode unattended || return 1
    [ -x /opt/lampp/lampp ] || return 1
    # Cada aluno cria e altera os próprios arquivos, sem apagar os dos outros (sticky)
    chmod 1777 /opt/lampp/htdocs
    # O painel do XAMPP precisa de root: o Apache e o MariaDB sobem com o computador
    cat > /etc/systemd/system/seduc-xampp.service <<'EOF_XAMPP'
[Unit]
Description=SEDUC - XAMPP (Apache, MariaDB e PHP)
After=network.target

[Service]
Type=forking
ExecStart=/opt/lampp/lampp start
ExecStop=/opt/lampp/lampp stop
RemainAfterExit=yes

[Install]
WantedBy=multi-user.target
EOF_XAMPP
    systemctl daemon-reload
    systemctl enable --now seduc-xampp.service || true
    atalho xampp-site.desktop "XAMPP - site local" "Abre o http://localhost no navegador" \
        "xdg-open http://localhost/" applications-internet "Development;"
    atalho xampp-htdocs.desktop "XAMPP - pasta htdocs" "Pasta dos sites do XAMPP (/opt/lampp/htdocs)" \
        "xdg-open /opt/lampp/htdocs" folder "Development;"
}

instalar_packettracer() {
    disponivel packettracer || { echo "Packet Tracer sem endereço do .deb"; return 1; }
    baixar "$PACKETTRACER_URL" "$PACKETTRACER_SHA" "$TMP/packettracer.deb" || return 1
    # O 9.0.1 é um AppImage dentro do .deb (/opt/pt/packettracer.AppImage, com FUSE 2:
    # libfuse2t64 e fuse3 vêm na ISO) e não pergunta nada no debconf
    apt_instalar "$TMP/packettracer.deb"
}

# Depois de alguns snaps: interfaces que o snap não liga sozinho
pos_instalar() {
    case "$1" in
        arduino) snap connect arduino:raw-usb 2>/dev/null || true ;;
    esac
}

instalar_item() {
    local CHAVE="$1" TIPO ALVO ARGS=()
    TIPO=$(item "$CHAVE" 5)
    ALVO=$(item "$CHAVE" 6)
    case "$TIPO" in
        apt)
            read -r -a ARGS <<< "$ALVO"
            apt_instalar "${ARGS[@]}"
            ;;
        snap)
            read -r -a ARGS <<< "$ALVO"
            snap install "${ARGS[@]}"
            ;;
        arquivo)
            if declare -F "instalar_$CHAVE" >/dev/null; then
                "instalar_$CHAVE"
            else
                echo "Sem a função instalar_$CHAVE"
                return 1
            fi
            ;;
        *)
            echo "Tipo desconhecido no catálogo: $TIPO"
            return 1
            ;;
    esac
}

# pam_group: os grupos dos programas instalados para todos, no login (usuários do AD
# não podem ir para grupos locais pelo usermod)
atualizar_grupos() {
    local CHAVE G LISTA=() UNICOS
    while IFS='|' read -r _ CHAVE _ _ _ _ G; do
        [ -n "$G" ] || continue
        instalado "$CHAVE" || continue
        IFS=',' read -r -a GS <<< "$G"
        for G in "${GS[@]}"; do
            getent group "$G" >/dev/null && LISTA+=("$G")
        done
    done < <(catalogo)
    UNICOS=$(printf '%s\n' "${LISTA[@]}" | sort -u | paste -sd, -)
    [ -n "$UNICOS" ] || return 0
    [ "$(cat "$GRUPOS_ARQ" 2>/dev/null)" = "$UNICOS" ] && grep -q '^# SEDUC-INICIO' "$GROUP_CONF" && return 0

    sed -i '/^# SEDUC-INICIO/,/^# SEDUC-FIM/d' "$GROUP_CONF"
    {
        echo "# SEDUC-INICIO (instalar_programas.sh): grupos dos programas do laboratório"
        echo "*;*;*;Al0000-2400;$UNICOS"
        echo "# SEDUC-FIM"
    } >> "$GROUP_CONF"
    echo "$UNICOS" > "$GRUPOS_ARQ"
    printf '%s\n' "Name: Grupos dos programas do laboratório (SEDUC)" "Default: no" "Priority: 0" \
        "Auth-Type: Additional" "Auth:" "	optional	pam_group.so" > "$PERFIL_GRUPOS_ARQ"
    DEBIAN_FRONTEND=noninteractive pam-auth-update --enable "$PERFIL_GRUPOS"
    relatorio "Grupos no login" "$UNICOS (valem no próximo login)"
}

##########
## MAIN ##
##########
if [ "${1:-}" = "--listar" ]; then
    listar
    exit 0
fi

if [[ $EUID -ne 0 ]]; then
    echo "Este script precisa ser executado como root."
    exit 1
fi

mkdir -p "$(dirname "$LOG")"
[ -f "$LOG" ] && mv -f "$LOG" "$LOG.bak"
exec 3>&1 >"$LOG" 2>&1
: > "$RELATORIO"
echo "===== INÍCIO $(date) - versão $SCRIPT_VERSION ====="
echo "Pedido: $*"

if grep -q "casper" /proc/cmdline; then
    mensagem "O sistema está no modo de teste (Live): instale o sistema primeiro."
    relatorio "Programas" "FALHA: modo de teste (Live)"
    exit 2
fi

PEDIDOS=()
for CHAVE in "$@"; do
    if [[ "$CHAVE" =~ ^[a-z0-9]+$ ]] && [ -n "$(item "$CHAVE" 2)" ]; then
        PEDIDOS+=("$CHAVE")
    else
        relatorio "$CHAVE" "FALHA: não está no catálogo"
    fi
done
[ ${#PEDIDOS[@]} -gt 0 ] || { mensagem "Nenhum programa válido escolhido."; exit 2; }

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

# Uma atualização da lista do apt para todos os pacotes
for CHAVE in "${PEDIDOS[@]}"; do
    case "$(item "$CHAVE" 5)" in
        apt|arquivo)
            mensagem "Atualizando a lista de pacotes (espera o atualizador do sistema, se estiver rodando)..."
            progresso 2
            apt-get -o DPkg::Lock::Timeout="$APT_ESPERA" update || true
            break
            ;;
    esac
done

TOTAL=${#PEDIDOS[@]}
N=0
for CHAVE in "${PEDIDOS[@]}"; do
    NOME=$(item "$CHAVE" 3)
    N=$((N + 1))
    progresso $(( 5 + (N - 1) * 90 / TOTAL ))
    if instalado "$CHAVE"; then
        relatorio "$NOME" "já estava instalado"
        continue
    fi
    if ! disponivel "$CHAVE"; then
        relatorio "$NOME" "FALHA: arquivo de instalação ainda sem endereço"
        continue
    fi
    mensagem "Instalando $NOME ($N de $TOTAL)..."
    if instalar_item "$CHAVE" && instalado "$CHAVE"; then
        pos_instalar "$CHAVE"
        relatorio "$NOME" "instalado"
    else
        relatorio "$NOME" "FALHA (detalhes em $LOG)"
    fi
done

mensagem "Concluindo..."
progresso 96
atualizar_grupos
progresso 100

echo "===== FIM $(date) ====="
grep -q '|FALHA' "$RELATORIO" && exit 2
exit 0
