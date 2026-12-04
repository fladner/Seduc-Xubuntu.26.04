#!/usr/bin/env bash

# Página "Programas do laboratório" da Central do Suporte: instala, sob pedido da
# escola, programas que não vêm na ISO, separados por categoria.
#   pagina    os programas do catálogo, com o que já está instalado
#   instalar  tarefa: instala os marcados pelo instalar_programas.sh (root, via pkexec,
#             com a senha do administrador)
# A lista é o /usr/local/seduc/programas/catalogo.conf: um programa novo é uma linha lá.

set -uo pipefail
. "${CENTRAL_SCRIPTS:-/usr/local/seduc/scripts}/central_pagina.sh"

INSTALAR="${CENTRAL_SCRIPTS:-/usr/local/seduc/scripts}/instalar_programas.sh"
RELATORIO="/usr/local/seduc/logs/instalar_programas.relatorio"
LOG="/usr/local/seduc/logs/instalar_programas.log"

###############
## FUNCTIONS ##
###############
pagina() {
    local CAT CHAVE NOME DESC SIT ATUAL="" ABERTO=0
    p "Programas para os laboratórios de informática, instalados quando a escola pedir. Os que já vêm no sistema (LibreOffice, GIMP, Inkscape, Synaptic) não aparecem aqui."
    if grep -q "casper" /proc/cmdline; then
        erro "O sistema está no modo de teste (Live): instale o sistema primeiro."
        return 0
    fi

    formulario_tarefa instalar
    while IFS='|' read -r CAT CHAVE NOME DESC SIT; do
        if [ "$CAT" != "$ATUAL" ]; then
            [ "$ABERTO" = 1 ] && fim_grupo
            grupo "$CAT"
            ATUAL="$CAT"
            ABERTO=1
        fi
        case "$SIT" in
            instalado)    printf '<p class="ok">%s: já instalado</p>\n' "$(esc "$NOME")" ;;
            indisponivel) printf '<p class="secundario">%s: indisponível (falta o arquivo de instalação)</p>\n' "$(esc "$NOME")" ;;
            *)            marcar "$CHAVE" "$NOME - $DESC" ;;
        esac
    done < <("$INSTALAR" --listar)
    [ "$ABERTO" = 1 ] && fim_grupo

    secundario "Pede a senha do administrador. Precisa de internet; alguns programas têm mais de 1 GB e a instalação pode levar bastante tempo. Arduino, Android Studio e máquinas virtuais valem para todos os usuários a partir do próximo login."
    botao "Instalar"
    fim_formulario
}

instalar() {
    local CHAVE SIT ESCOLHIDOS=() STATUS ITEM RES
    while IFS='|' read -r _ CHAVE _ _ SIT; do
        [ "$SIT" = disponivel ] && [ "$(campo "$CHAVE")" = 1 ] && ESCOLHIDOS+=("$CHAVE")
    done < <("$INSTALAR" --listar)
    if [ ${#ESCOLHIDOS[@]} -eq 0 ]; then
        aviso_fim "Marque pelo menos um programa."
        return 1
    fi

    mensagem "Confirmando a senha do administrador..."
    progresso 1
    pkexec "$INSTALAR" "${ESCOLHIDOS[@]}"
    STATUS=$?

    case "$STATUS" in
        126|127)
            aviso_fim "A senha do administrador não foi confirmada. Nada foi instalado."
            return 1
            ;;
    esac
    if [ -s "$RELATORIO" ]; then
        while IFS='|' read -r ITEM RES; do
            echo "$ITEM: $RES"
        done < "$RELATORIO"
    fi
    if [ "$STATUS" = 0 ]; then
        aviso_fim "Programas instalados. Eles já aparecem no menu."
    else
        aviso_fim "Algum programa não foi instalado. Veja a lista acima; detalhes em $LOG."
        return 1
    fi
}

##########
## MAIN ##
##########
case "${1:-pagina}" in
    pagina)   pagina ;;
    instalar) instalar ;;
    *) erro "Ação desconhecida."; exit 1 ;;
esac
