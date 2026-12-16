#!/usr/bin/env bash

# Página "Banco do Brasil" da Central do Suporte: instala o módulo de segurança do BB
# (Warsaw, da GAS Tecnologia / Topaz OFD) para todos os usuários.
#   pagina    situação do módulo; com o instalador baixado, a licença para aceitar
#   licenca   tarefa: baixa o instalador da GAS (sem root) e prepara a licença
#   instalar  tarefa: com a licença aceita, instala pelo instalar_warsaw.sh (root, via
#             pkexec, com a senha do administrador)
# Os atalhos dos navegadores e o módulo de cada usuário ficam com o warsaw_usuario.sh,
# em todo login.

set -uo pipefail
. "${CENTRAL_SCRIPTS:-/usr/local/seduc/scripts}/central_pagina.sh"

INSTALAR="${CENTRAL_SCRIPTS:-/usr/local/seduc/scripts}/instalar_warsaw.sh"
PASTA="${XDG_CACHE_HOME:-$HOME/.cache}/seduc-warsaw"
LICENCA="$PASTA/licenca.txt"
RUN="$PASTA/ubuntu_64bits.run"
LOG="/usr/local/seduc/logs/instalar_warsaw.log"

###############
## FUNCTIONS ##
###############
sim_nao() { [ "$1" = 1 ] && echo "sim" || echo "não"; }

pagina() {
    local CHAVE VALOR INSTALADO="" TESTADA="" SERVICO="" PORTA=0 USUARIO=0 ACEITA=0
    p "Módulo de segurança (Warsaw) que o Banco do Brasil pede para entrar na conta pelo navegador. Vale para todos os usuários do computador, antigos e novos, no Firefox e no Chrome."
    if grep -q "casper" /proc/cmdline; then
        erro "O sistema está no modo de teste (Live): instale o sistema primeiro."
        return 0
    fi
    while IFS='|' read -r CHAVE VALOR; do
        case "$CHAVE" in
            INSTALADO) INSTALADO="$VALOR" ;;
            TESTADA)   TESTADA="$VALOR" ;;
            SERVICO)   SERVICO="$VALOR" ;;
            PORTA)     PORTA="$VALOR" ;;
            USUARIO)   USUARIO="$VALOR" ;;
            LICENCA)   ACEITA="$VALOR" ;;
        esac
    done < <("$INSTALAR" --situacao 2>/dev/null)

    grupo "Situação"
    tabela_inicio
    linha "Módulo instalado" "${INSTALADO:-não}"
    if [ -n "$INSTALADO" ]; then
        linha "Serviço" "$SERVICO"
        linha "Navegador encontra o módulo (porta 30900)" "$(sim_nao "$PORTA")"
        linha "Módulo deste usuário em execução" "$(sim_nao "$USUARIO")"
        linha "Licença aceita" "$(sim_nao "$ACEITA")"
    fi
    tabela_fim
    if [ -n "$INSTALADO" ] && [ "$INSTALADO" != "$TESTADA" ]; then
        erro "Esta versão ($INSTALADO) não é a testada no Ubuntu 26.04 ($TESTADA): a do site do BB (2.21.5) não abre a porta 30900. Reinstale abaixo."
    elif [ -n "$INSTALADO" ] && [ "$PORTA" = 1 ]; then
        ok "Módulo funcionando. Se o site do BB ainda não reconhecer, feche e abra o navegador."
        secundario "O Firefox e o Chrome já vêm liberados para o site do BB e da Caixa conversarem com o módulo. Se o navegador perguntar se o site pode acessar outros aplicativos e serviços deste dispositivo, clique em Permitir e marque para lembrar a escolha."
    fi
    fim_grupo

    if [ -s "$LICENCA" ] && [ -s "$RUN" ]; then
        formulario_tarefa instalar
        grupo "Licença de uso do Warsaw (Topaz OFD / GAS Tecnologia)"
        pre < "$LICENCA"
        marcar aceito "Li e aceito a licença de uso do módulo de segurança"
        fim_grupo
        secundario "Pede a senha do administrador. Feche o Firefox e o Chrome antes. Os outros usuários recebem os ajustes no próximo login."
        if [ -n "$INSTALADO" ]; then botao "Reinstalar o módulo $TESTADA"; else botao "Instalar o módulo"; fi
        fim_formulario
    else
        formulario_tarefa licenca
        secundario "Primeiro passo: baixar o instalador do site da GAS Tecnologia (fabricante do módulo, cerca de 8 MB) e ler a licença de uso."
        botao "Baixar o instalador e ver a licença"
        fim_formulario
    fi
}

licenca() {
    mensagem "Baixando o instalador do módulo..."
    progresso 1
    if ! "$INSTALAR" --licenca "$PASTA"; then
        aviso_fim "Não foi possível preparar o instalador. Veja as mensagens acima."
        return 1
    fi
    aviso_fim "Instalador baixado e conferido. Volte à página Banco do Brasil para ler e aceitar a licença."
}

instalar() {
    local STATUS
    if [ "$(campo aceito)" != 1 ]; then
        aviso_fim "Para instalar, marque que leu e aceita a licença de uso."
        return 1
    fi
    if [ ! -s "$RUN" ]; then
        aviso_fim "O instalador não foi encontrado. Volte à página e baixe de novo."
        return 1
    fi
    mensagem "Confirmando a senha do administrador..."
    progresso 1
    pkexec "$INSTALAR" --instalar "$RUN"
    STATUS=$?
    case "$STATUS" in
        0)
            rm -f "$RUN"
            aviso_fim "Módulo do Banco do Brasil instalado. Feche e abra o navegador antes de entrar no site do BB." ;;
        126|127)
            aviso_fim "A senha do administrador não foi confirmada. Nada foi instalado."
            return 1 ;;
        *)
            aviso_fim "O módulo não foi instalado. Veja as mensagens acima; detalhes em $LOG."
            return 1 ;;
    esac
}

##########
## MAIN ##
##########
case "${1:-pagina}" in
    pagina)   pagina ;;
    licenca)  licenca ;;
    instalar) instalar ;;
    *) erro "Ação desconhecida."; exit 1 ;;
esac
