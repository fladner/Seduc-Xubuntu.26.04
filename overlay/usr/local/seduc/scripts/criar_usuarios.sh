#!/usr/bin/env bash

# Chamado pelo welcome.sh via pkexec com os logins marcados, na ordem da lista.
# Uso: criar_usuarios.sh --seduc | [--id <escola|crede> <INEP|CREDE> <AMBIENTE> <nome da escola> [--descricao <texto>] | --manter-nome] [--outro <login>] [login...]
# --outro: usuário com o login digitado pelo técnico, senha igual ao login e os mesmos
# grupos dos usuários da escola; recusa login inválido, dos usuários da lista ou que já
# exista no computador (sairia com código 3).
# Com --id (Central do Suporte), o nome do computador vem do identificar_computador.sh;
# --descricao diz que local é o ambiente OUT (Outros);
# sem ele, do primeiro usuário marcado, como antes.

set -euo pipefail

SCRIPT_VERSION="1.8-0"

#####################
## VARIABLE GLOBAL ##
#####################
SCRIPTS="/usr/local/seduc/scripts"
LOG="/usr/local/seduc/logs/criar_usuarios.log"
FLAG="/usr/local/seduc/flags/pos-install"

# Nome exibido de cada usuário da escola. Mantenha em sincronia com welcome.sh
declare -A NOMES=(
    ["direcao"]="Direção"
    ["coordenacao"]="Coordenação"
    ["secretaria"]="Secretaria"
    ["financeiro"]="Financeiro"
    ["professores"]="Professores"
    ["multimeios"]="Multimeios"
    ["aee"]="AEE"
    ["gremio"]="Grêmio"
)

# Login do "outro" usuário: devolve o motivo da recusa (sucesso = inválido)
login_outro_invalido() {
    local L="$1" LC_ALL=C
    if [[ ! "$L" =~ ^[a-z][a-z0-9_-]{2,31}$ ]]; then
        echo "use de 3 a 32 letras minúsculas sem acento, números, - ou _, começando por letra"
        return 0
    fi
    if [[ "$L" == "aluno" || -n "${NOMES[$L]:-}" ]]; then
        echo "é um dos usuários da lista; marque-o lá"
        return 0
    fi
    if getent passwd "$L" >/dev/null || getent group "$L" >/dev/null; then
        echo "já existe um usuário ou grupo com esse nome neste computador"
        return 0
    fi
    return 1
}

# Abreviação usada no hostname (esc-<abrev>-<serial>)
declare -A ABREV=(
    ["direcao"]="dir"
    ["coordenacao"]="coord"
    ["secretaria"]="sec"
    ["financeiro"]="fin"
    ["professores"]="prof"
    ["multimeios"]="multi"
    ["aee"]="aee"
    ["gremio"]="gre"
)

#########
## LOG ##
#########
mkdir -p "$(dirname "$LOG")"
[ -f "$LOG" ] && mv -f "$LOG" "$LOG.bak"
exec > >(tee "$LOG") 2>&1

echo "===== INÍCIO $(date) - versão $SCRIPT_VERSION ====="
echo "Usuários pedidos: $*"

##########
## MAIN ##
##########
if [[ $EUID -ne 0 ]]; then
    echo "Este script precisa ser executado como root."
    exit 1
fi

# --seduc (Boas-vindas na opção SEDUC): não cria usuários locais, o login é pelo AD;
# só marca a pós-instalação como feita (a Boas-vindas para de abrir no login)
if [[ "${1:-}" == "--seduc" ]]; then
    echo "--- SEDUC: nenhum usuário local criado; nome do computador mantido: $(hostname)"
    mkdir -p "$(dirname "$FLAG")"
    touch "$FLAG"
    echo "===== FIM $(date) ====="
    exit 0
fi

IDENT=()
MANTER_NOME=0
if [[ "${1:-}" == "--manter-nome" ]]; then
    MANTER_NOME=1
    shift
elif [[ "${1:-}" == "--id" ]]; then
    if [[ $# -lt 5 ]]; then
        echo "--id pede tipo, código, ambiente e nome da escola."
        exit 1
    fi
    IDENT=("$2" "$3" "$4" "$5")
    shift 5
    if [[ "${1:-}" == "--descricao" ]]; then
        IDENT+=("${2:-}")
        shift 2 || shift $#
    fi
fi

OUTRO=""
if [[ "${1:-}" == "--outro" ]]; then
    OUTRO="${2:-}"
    shift 2 || shift $#
    if MOTIVO=$(login_outro_invalido "$OUTRO"); then
        echo "Usuário \"$OUTRO\" recusado: $MOTIVO"
        exit 3
    fi
fi

if [[ $# -eq 0 && -z "$OUTRO" ]]; then
    echo "Nenhum usuário informado."
    exit 1
fi

ALUNO=0
ESCOLA=()

for LOGIN in "$@"; do
    if [[ "$LOGIN" == "aluno" ]]; then
        ALUNO=1
    elif [[ -n "${NOMES[$LOGIN]:-}" ]]; then
        ESCOLA+=("$LOGIN")
    else
        echo "Usuário inválido: $LOGIN"
        exit 1
    fi
done

# --manter-nome (Boas-vindas sem INEP): os scripts de perfil trocam o nome do
# computador; o nome de antes volta no fim
NOME_ANTES=$(hostnamectl hostname 2>/dev/null || hostname)
HOSTS_ANTES=$(grep -m1 '^127\.0\.1\.1' /etc/hosts || true)

# Outro usuário (digitado pelo técnico): antes dos da lista, para não ser ele a dar o
# nome do computador. Sozinho (sem --id, sem usuários da lista e sem o Aluno), o nome
# de antes volta no fim, como no --manter-nome.
if [[ -n "$OUTRO" ]] && (( ${#IDENT[@]} == 0 && ${#ESCOLA[@]} == 0 && ! ALUNO )); then
    MANTER_NOME=1
fi
if [[ -n "$OUTRO" ]]; then
    echo "--- Configurando o usuário digitado ($OUTRO)"
    "$SCRIPTS/configurar_perfil_escola.sh" "$OUTRO" "$OUTRO" "$OUTRO" "outro" "esc"
fi

# Cada script de perfil define hostname e tema, então o último a rodar vence.
# Rodamos em ordem inversa para que o primeiro marcado defina o computador.
for (( i=${#ESCOLA[@]}-1; i>=0; i-- )); do
    LOGIN="${ESCOLA[$i]}"
    echo "--- Configurando ${NOMES[$LOGIN]} ($LOGIN)"
    "$SCRIPTS/configurar_perfil_escola.sh" \
        "$LOGIN" "${NOMES[$LOGIN]}" "$LOGIN" "${ABREV[$LOGIN]}" "esc"
done

# Aluno: só cria o usuário (sem as mudanças do antigo perfil laboratório)
if (( ALUNO )); then
    echo "--- Criando o usuário Aluno"
    "$SCRIPTS/configurar_perfil_lab.sh" "Aluno" "alu" "lab"
fi

# Por último: o nome pela escola/CREDE, ambiente e serial substitui o dos perfis
if (( ${#IDENT[@]} )); then
    echo "--- Identificando o computador"
    "$SCRIPTS/identificar_computador.sh" "${IDENT[@]}"
elif (( MANTER_NOME )) && [[ -n "$NOME_ANTES" ]]; then
    echo "--- Mantendo o nome do computador: $NOME_ANTES"
    hostnamectl hostname "$NOME_ANTES"
    if [[ -n "$HOSTS_ANTES" ]]; then
        sed -i "s/^127\.0\.1\.1.*/$HOSTS_ANTES/" /etc/hosts
    fi
else
    # Sem --id (welcome em yad): os perfis dão o nome esc-<perfil>-<serial>, que pode
    # passar de 15 caracteres; corta o serial pelo começo, ficam os últimos dígitos.
    NOME=$(hostnamectl hostname 2>/dev/null || hostname)
    if (( ${#NOME} > 15 )); then
        if [[ "$NOME" =~ ^(.*-)([^-]+)$ ]] && (( ${#BASH_REMATCH[1]} <= 12 )); then
            CURTO="${BASH_REMATCH[1]}${BASH_REMATCH[2]: -$(( 15 - ${#BASH_REMATCH[1]} ))}"
        else
            CURTO="${NOME:0:15}"
            CURTO="${CURTO%%-}"
        fi
        echo "--- Nome do computador encurtado para 15 caracteres: $NOME -> $CURTO"
        hostnamectl hostname "$CURTO"
        sed -i "/^127\.0\.1\.1[[:space:]]/s/\b$NOME\b/$CURTO/g" /etc/hosts
    fi
fi

echo "===== FIM $(date) ====="
