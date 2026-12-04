#!/usr/bin/env bash

# NumLock no início: ligado nos desktops e desligado nos notebooks (nos notebooks
# com teclado numérico embutido nas letras, ligado troca letras por números).
# Roda na tela de login (greeter-setup-script do LightDM, como root) e no início da
# sessão (/etc/X11/Xsession.d/56seduc-numlock). Substitui o "auto" do Xubuntu
# (55numlockx), que liga também em notebook com qualquer teclado USB, e o XFCE não
# restaura o estado da sessão anterior (RestoreNumlock no keyboards.xml padrão).
# Uso: numlock.sh            liga ou desliga pelo tipo de computador
#      numlock.sh --tipo     só mostra "desktop" ou "notebook"

# Nunca impede a tela de login ou a sessão de abrir
set -u

SCRIPT_VERSION="1.7-12"

#####################
## VARIABLE GLOBAL ##
#####################
CHASSIS="/sys/class/dmi/id/chassis_type"
# Tipos de gabinete do SMBIOS: portátil, notebook, laptop de mão, subnotebook,
# conversível, destacável
CHASSIS_NOTEBOOK=" 8 9 10 14 31 32 "

###############
## FUNCTIONS ##
###############
notebook() {
    local TIPO
    TIPO=$(cat "$CHASSIS" 2>/dev/null)
    if [ -n "$TIPO" ] && [ "$TIPO" != 1 ] && [ "$TIPO" != 2 ]; then
        [[ "$CHASSIS_NOTEBOOK" == *" $TIPO "* ]]
        return
    fi
    # BIOS sem o tipo ("outro"/"desconhecido"): o laptop-detect procura bateria
    if command -v laptop-detect >/dev/null 2>&1; then
        laptop-detect
        return
    fi
    return 1
}

##########
## MAIN ##
##########
if notebook; then TIPO=notebook; ESTADO=off; else TIPO=desktop; ESTADO=on; fi

if [ "${1:-}" = "--tipo" ]; then
    echo "$TIPO"
    exit 0
fi

command -v numlockx >/dev/null 2>&1 && numlockx "$ESTADO" 2>/dev/null
exit 0
