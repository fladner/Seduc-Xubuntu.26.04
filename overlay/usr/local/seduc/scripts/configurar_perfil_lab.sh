#!/usr/bin/env bash

# Cria o usuário aluno (Boas-vindas, pelo criar_usuarios.sh).
# Desde a 1.7-11 só cria o usuário: não troca mais o nome do computador, o painel,
# a área de trabalho, o protetor de tela nem os atalhos, e não apaga a configuração
# do XFCE dos outros usuários (o antigo "perfil laboratório", abandonado).
# Uso: configurar_perfil_lab.sh <nome> <abreviação> <rótulo>   (argumentos mantidos
# por compatibilidade; não são mais usados)

set -euo pipefail

SCRIPT_VERSION="1.7-11"

#####################
## VARIABLE GLOBAL ##
#####################
FLAG="/usr/local/seduc/flags/pos-install"

###############
## FUNCTIONS ##
###############
# Função para criar o usuário e senha padrão
criar_user() {
    local USUARIO="aluno"
    local SENHA="aluno"
    local FULLNAME="Aluno"
    # Sem nopasswdlogin: o aluno entra com senha
    local GRUPOS="audio,bluetooth,dialout,netdev,video"

    # Se o usuário já existir ele atualiza.
    if id -u "$USUARIO" &>/dev/null; then
        echo "Usuário '$FULLNAME' já existe. Atualizando..."
    else
        echo "Criando usuário '$USUARIO'..."
        useradd -m -s /bin/bash -c "$FULLNAME" "$USUARIO"
    fi

    echo "${USUARIO}:${SENHA}" | chpasswd

    for g in ${GRUPOS//,/ }; do
        if getent group "$g" >/dev/null; then
            usermod -aG "$g" "$USUARIO"
        fi
    done

    # Instalações da v1.0 deixavam o aluno entrar sem senha
    if id -nG "$USUARIO" | tr ' ' '\n' | grep -qx nopasswdlogin; then
        gpasswd -d "$USUARIO" nopasswdlogin
    fi
}

##########
## MAIN ##
##########
criar_user

# cria flag
mkdir -p "$(dirname "$FLAG")"
touch "$FLAG"
