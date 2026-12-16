#!/usr/bin/env bash

# Módulo de segurança do Banco do Brasil (Warsaw) para cada usuário, em todo login
# (/etc/xdg/autostart/seduc-warsaw.desktop): vale para os usuários antigos e os novos,
# locais e do domínio. Sem o Warsaw instalado, não faz nada.
#  1. No Ubuntu 26.04 o Firefox usa ~/.config/mozilla/firefox e o Chrome
#     ~/.local/share/pki/nssdb, mas o Warsaw só procura ~/.mozilla/firefox e ~/.pki/nssdb
#     para instalar o certificado "Warsaw Personal CA": cria atalhos das pastas antigas
#     para as novas (se a pasta antiga já existir de verdade, fica como está).
#  2. Sobe o módulo do usuário ("warsaw start"); o pacote não traz autostart.
#  3. Se um navegador ainda não tinha perfil (usuário novo), espera ele aparecer, por até
#     30 minutos, e reinicia o módulo para gravar o certificado nele.
# Uso: warsaw_usuario.sh [--agora]
#   --agora (instalar_warsaw.sh, como o usuário): só cria os atalhos e encerra o módulo
#   do usuário; o "warsaw start" do root, logo depois, sobe de novo com a sessão dele.

set -uo pipefail

SCRIPT_VERSION="1.8-0"

#####################
## VARIABLE GLOBAL ##
#####################
CORE="/usr/local/bin/warsaw/core"
WARSAW="/usr/bin/warsaw"
FIREFOX_ANTIGO="$HOME/.mozilla/firefox"
FIREFOX_NOVO="${XDG_CONFIG_HOME:-$HOME/.config}/mozilla/firefox"
NSS_ANTIGO="$HOME/.pki/nssdb"
NSS_NOVO="${XDG_DATA_HOME:-$HOME/.local/share}/pki/nssdb"
ESPERA_MAX=1800
INTERVALO=30

###############
## FUNCTIONS ##
###############
# atalho <pasta antiga> <pasta nova>
atalho() {
    local ANTIGO="$1" NOVO="$2"
    if [ -L "$ANTIGO" ]; then
        # Atalho já existe (nosso ou não): só garante a pasta de destino
        [ -e "$ANTIGO" ] || mkdir -p "$(readlink -m "$ANTIGO")"
        return 0
    fi
    [ -e "$ANTIGO" ] && return 0
    mkdir -p "$NOVO" "$(dirname "$ANTIGO")"
    ln -s "$NOVO" "$ANTIGO"
}

# Bancos de certificados (cert9.db) dos navegadores: "<perfis do Firefox> <Chrome 0/1>"
bancos() {
    local F C=0
    F=$(find -L "$FIREFOX_ANTIGO" -mindepth 2 -maxdepth 2 -name cert9.db 2>/dev/null | wc -l)
    [ -f "$NSS_ANTIGO/cert9.db" ] && C=1
    echo "$F $C"
}

# Os dois navegadores já têm banco de certificados?
completo() {
    local F C
    read -r F C <<< "$1"
    [ "$F" -ge 1 ] && [ "$C" -ge 1 ]
}

reiniciar_modulo() {
    pkill -u "$(id -u)" -fx "$CORE" 2>/dev/null
    sleep 2
    "$WARSAW" start >/dev/null 2>&1
}

##########
## MAIN ##
##########
[ -x "$CORE" ] && [ -x "$WARSAW" ] || exit 0
[ "$(id -u)" -ne 0 ] || exit 0

atalho "$FIREFOX_ANTIGO" "$FIREFOX_NOVO"
atalho "$NSS_ANTIGO" "$NSS_NOVO"

ANTES=$(bancos)
if [ "${1:-}" = "--agora" ]; then
    pkill -u "$(id -u)" -fx "$CORE" 2>/dev/null
    exit 0
fi
"$WARSAW" start >/dev/null 2>&1

# Firefox e Chrome com perfil: nada a esperar
completo "$ANTES" && exit 0
DECORRIDO=0
while [ "$DECORRIDO" -lt "$ESPERA_MAX" ]; do
    sleep "$INTERVALO"
    DECORRIDO=$((DECORRIDO + INTERVALO))
    AGORA=$(bancos)
    if [ "$AGORA" != "$ANTES" ]; then
        # Espera o navegador terminar de criar o perfil antes de reiniciar o módulo
        sleep 10
        reiniciar_modulo
        ANTES=$AGORA
        completo "$ANTES" && exit 0
    fi
done
exit 0
