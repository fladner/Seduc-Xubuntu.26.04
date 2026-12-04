#!/usr/bin/env bash

# Papel de parede do domínio (AvisoTela), como no Windows da SEDUC: no login de um
# usuário do AD, a imagem de \\sedsrv2012\AvisoTela vira o papel de parede, esticada
# no tamanho da tela. A pasta não fica montada: a imagem é baixada só neste momento
# (smbclient com o ticket Kerberos do login) para ~/.local/share/seduc, que também
# serve de cópia para o login fora da rede.
# XFCE (Xubuntu SEDUC), KDE Plasma (Kubuntu) e GNOME (Ubuntu), pelo autostart.
# Uso: aviso_tela.sh   (sessão do próprio usuário)

# Sem "set -e": no login, um erro aqui não pode atrapalhar a sessão.
set -uo pipefail

SCRIPT_VERSION="1.7-12"

#####################
## VARIABLE GLOBAL ##
#####################
SERVIDOR="//sedsrv2012.seduc.ce.gov.br/AvisoTela"
LOCAL="${XDG_DATA_HOME:-$HOME/.local/share}/seduc"
LOG="${XDG_CACHE_HOME:-$HOME/.cache}/seduc-aviso-tela.log"
# Faixa do idmap do smb.conf do ingresso (usuários do AD)
UID_MIN=1000000
UID_MAX=19999999
# XFCE: 3 = esticado (a imagem ocupa a tela inteira)
ESTILO_XFCE=3

###############
## FUNCTIONS ##
###############
log() { echo "$(date '+%F %T') - $*" >> "$LOG"; }

# Baixa a imagem do servidor para um arquivo temporário: o JPG e, sem ele, o BMP (nomes
# como no Windows). Uma listagem acha o nome; fora da rede falha de uma vez só.
# Devolve o caminho baixado.
baixar_servidor() {
    local LISTA NOME="" N TMP
    LISTA=$(timeout 20 smbclient "$SERVIDOR" --use-kerberos=required -c 'ls AvisoTela.*' 2>/dev/null) || return 1
    for N in jpg jpeg png bmp; do
        NOME=$(awk -v n="avisotela.$N" 'tolower($1) == n {print $1; exit}' <<< "$LISTA")
        [ -n "$NOME" ] && break
    done
    [ -n "$NOME" ] || return 1
    TMP=$(mktemp -d "$LOCAL/.baixando.XXXXXX") || return 1
    timeout 30 smbclient "$SERVIDOR" --use-kerberos=required \
        -c "get \"$NOME\" \"$TMP/$NOME\"" >/dev/null 2>&1
    if [ -s "$TMP/$NOME" ]; then
        echo "$TMP/$NOME"
        return 0
    fi
    rm -rf "$TMP"
    return 1
}

# Copia para a pasta local só quando mudou; devolve o caminho local
copiar_local() {
    local ORIGEM="$1" EXT DESTINO
    EXT="${ORIGEM##*.}"
    DESTINO="$LOCAL/aviso-tela.${EXT,,}"
    mkdir -p "$LOCAL"
    if ! cmp -s "$ORIGEM" "$DESTINO"; then
        cp -f "$ORIGEM" "$DESTINO.tmp" && mv -f "$DESTINO.tmp" "$DESTINO" || return 1
        # Outra extensão de antes (o servidor trocou JPG por BMP, por exemplo)
        find "$LOCAL" -maxdepth 1 -name 'aviso-tela.*' ! -name "${DESTINO##*/}" -delete
        log "Imagem atualizada de $SERVIDOR/${ORIGEM##*/}"
    fi
    echo "$DESTINO"
}

aplicar_xfce() {
    local IMG="$1" I MON PROP
    for I in $(seq 1 30); do
        xfconf-query -c xfce4-desktop -l >/dev/null 2>&1 && break
        sleep 1
    done
    # Monitores conectados e as propriedades que o usuário já tiver (outras áreas)
    {
        xrandr --query 2>/dev/null | awk '/ connected/ {print "/backdrop/screen0/monitor" $1 "/workspace0"}'
        xfconf-query -c xfce4-desktop -l 2>/dev/null | sed -n 's|/last-image$||p'
    } | sort -u | while read -r PROP; do
        xfconf-query -c xfce4-desktop -p "$PROP/last-image" -n -t string -s "$IMG" >/dev/null 2>&1
        xfconf-query -c xfce4-desktop -p "$PROP/image-style" -n -t int -s "$ESTILO_XFCE" >/dev/null 2>&1
        xfconf-query -c xfce4-desktop -p "$PROP/image-show" -n -t bool -s true >/dev/null 2>&1
    done
}

aplicar_kde() {
    local IMG="$1"
    sleep 5   # o plasmashell precisa estar de pé
    plasma-apply-wallpaperimage --fill-mode stretch "$IMG" >/dev/null 2>&1 ||
        plasma-apply-wallpaperimage "$IMG" >/dev/null 2>&1
}

aplicar_gnome() {
    local IMG="$1"
    gsettings set org.gnome.desktop.background picture-options 'stretched'
    gsettings set org.gnome.desktop.background picture-uri "file://$IMG"
    gsettings set org.gnome.desktop.background picture-uri-dark "file://$IMG" 2>/dev/null || true
}

##########
## MAIN ##
##########
UID_ATUAL=$(id -u)
(( UID_ATUAL >= UID_MIN && UID_ATUAL <= UID_MAX )) || exit 0   # só usuário do AD

mkdir -p "$(dirname "$LOG")"
[ -f "$LOG" ] && [ "$(stat -c %s "$LOG")" -gt 200000 ] && mv -f "$LOG" "$LOG.1"
log "===== versão $SCRIPT_VERSION ($USER, ${XDG_CURRENT_DESKTOP:-?})"

mkdir -p "$LOCAL"
# Ponto de montagem vazio do pam_mount de antes da 1.7-12 (rmdir não apaga com conteúdo)
rmdir "$HOME/.local/.netlogon" 2>/dev/null
# A rede ou o ticket do login podem demorar um pouco
for I in 1 2 3; do
    ORIGEM=$(baixar_servidor) && break
    sleep 5
done

if [ -n "${ORIGEM:-}" ]; then
    IMG=$(copiar_local "$ORIGEM") || IMG=""
    rm -rf "$(dirname "$ORIGEM")"
fi
# Fora da rede: a última cópia
if [ -z "${IMG:-}" ]; then
    IMG=$(ls -1 "$LOCAL"/aviso-tela.* 2>/dev/null | head -1)
    [ -n "$IMG" ] && log "Servidor fora de alcance: usando a cópia local"
fi
if [ -z "${IMG:-}" ]; then
    log "Sem imagem do AvisoTela (servidor fora de alcance e sem cópia local)"
    exit 0
fi

case "${XDG_CURRENT_DESKTOP:-}" in
    *XFCE*)  aplicar_xfce "$IMG" ;;
    *KDE*)   aplicar_kde "$IMG" ;;
    *GNOME*|*Unity*|*ubuntu*) aplicar_gnome "$IMG" ;;
    *) log "Ambiente ${XDG_CURRENT_DESKTOP:-desconhecido}: papel de parede não aplicado"; exit 0 ;;
esac
log "Papel de parede: $IMG"
exit 0
