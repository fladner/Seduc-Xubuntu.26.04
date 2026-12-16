#!/usr/bin/env bash

# Módulo de segurança do Banco do Brasil (Warsaw, da GAS Tecnologia / Topaz OFD), para a
# página "Banco do Brasil" da Central do Suporte.
#   instalar_warsaw.sh --licenca <pasta>   (usuário) baixa o instalador da GAS, confere o
#                                          SHA-256 e deixa a licença em <pasta>/licenca.txt
#   instalar_warsaw.sh --instalar <.run>   (root, via pkexec) instala o .deb de dentro do
#                                          instalador, com a licença já aceita na página
#   instalar_warsaw.sh --situacao          linhas CHAVE|valor para a página
# A versão do site do BB (2.21.5) sobe o serviço mas não abre a porta 127.0.0.1:30900
# no Ubuntu 26.04; a 2.21.9-2, baixada da própria GAS, funciona. O instalador .run é um
# executável com um zip anexado: ele não é executado, só aberto pelo zipfile do Python.
# Os atalhos das pastas dos navegadores e o módulo de cada usuário ficam com o
# warsaw_usuario.sh, chamado em todo login (/etc/xdg/autostart/seduc-warsaw.desktop).

set -euo pipefail

SCRIPT_VERSION="1.8-0"

#####################
## VARIABLE GLOBAL ##
#####################
URL="https://cloud.gastecnologia.com.br/gas/warsaw/install/ubuntu_64bits.run"
RUN_NOME="ubuntu_64bits.run"
RUN_SHA256="aef94e53a242556485d5309bb3a00ecea09380e5ab13474478ca7d72f59ada48"
DEB_MEMBRO="warsaw_setup/warsaw_2.21.9-2_amd64.deb"
DEB_SHA256="189847045ff2c0909cc2b6a10bf35a98e95f7ffe595223989748e5b569c86f8a"
DEB_VERSAO="2.21.9-2"
LICENCA_MEMBRO="warsaw_setup/license-pt.html"
# Cópia da ISO (debs/instaladores); sem ela, baixa do site da GAS
LOCAL="/usr/local/seduc/instaladores/$RUN_NOME"
CORE="/usr/local/bin/warsaw/core"
EULA="/usr/local/etc/warsaw/EULA"
LOG="/usr/local/seduc/logs/instalar_warsaw.log"
USUARIO_SCRIPT="/usr/local/seduc/scripts/warsaw_usuario.sh"

###############
## FUNCTIONS ##
###############
confere() {
    [ "$(sha256sum "$1" | cut -d' ' -f1)" = "$2" ]
}

# Extrai um arquivo do zip anexado ao .run: extrair <.run> <membro> <destino>
extrair() {
    python3 -I - "$1" "$2" "$3" <<'EOF'
import sys, zipfile, shutil
with zipfile.ZipFile(sys.argv[1]) as z, z.open(sys.argv[2]) as o, open(sys.argv[3], "wb") as d:
    shutil.copyfileobj(o, d)
EOF
}

# Licença em HTML -> texto
html_texto() {
    python3 -I - "$1" <<'EOF'
import sys, re, html.parser
class P(html.parser.HTMLParser):
    def __init__(self):
        super().__init__(); self.o = []; self.pula = 0
    def handle_starttag(self, t, a):
        if t in ("script", "style", "head"): self.pula += 1
        if t in ("p", "br", "div", "li", "h1", "h2", "h3", "h4", "tr"): self.o.append("\n")
    def handle_endtag(self, t):
        if t in ("script", "style", "head"): self.pula -= 1
        if t in ("p", "div", "li", "h1", "h2", "h3", "h4"): self.o.append("\n")
    def handle_data(self, d):
        if not self.pula: self.o.append(re.sub(r"\s+", " ", d))
p = P(); p.feed(open(sys.argv[1], encoding="utf-8", errors="replace").read())
t = re.sub(r"[ \t]*\n[ \t]*", "\n", "".join(p.o))
print(re.sub(r"\n{3,}", "\n\n", t).strip())
EOF
}

# --licenca <pasta>: como o próprio usuário, sem root
licenca() {
    local PASTA="$1" RUN
    mkdir -p "$PASTA"
    RUN="$PASTA/$RUN_NOME"
    if ! { [ -f "$RUN" ] && confere "$RUN" "$RUN_SHA256"; }; then
        rm -f "$RUN"
        if [ -r "$LOCAL" ] && confere "$LOCAL" "$RUN_SHA256"; then
            echo "Usando o instalador da ISO"
            cp "$LOCAL" "$RUN"
        else
            echo "Baixando o instalador do site da GAS Tecnologia..."
            if ! curl -fsSL --retry 3 -m 600 "$URL" -o "$RUN.parcial"; then
                rm -f "$RUN.parcial"
                echo "Não foi possível baixar o instalador: confira a internet."
                return 3
            fi
            mv -f "$RUN.parcial" "$RUN"
        fi
    fi
    if ! confere "$RUN" "$RUN_SHA256"; then
        rm -f "$RUN"
        echo "O instalador da GAS mudou e não confere com a versão testada ($DEB_VERSAO). Nada foi instalado; avise o suporte para atualizar o instalador."
        return 4
    fi
    extrair "$RUN" "$LICENCA_MEMBRO" "$PASTA/licenca.html"
    html_texto "$PASTA/licenca.html" > "$PASTA/licenca.txt"
    rm -f "$PASTA/licenca.html"
    echo "Licença pronta"
}

# --instalar <.run>: como root
instalar() {
    local ORIGEM="$1" RUN DEB QUEM
    # Global: o trap do EXIT roda depois que a função terminou
    TMP=$(mktemp -d)
    trap 'rm -rf -- "$TMP"' EXIT
    RUN="$TMP/$RUN_NOME"
    DEB="$TMP/warsaw_${DEB_VERSAO}_amd64.deb"
    # Cópia própria do root antes de conferir: o arquivo do usuário pode mudar depois
    cp -- "$ORIGEM" "$RUN"
    if ! confere "$RUN" "$RUN_SHA256"; then
        echo "O instalador não confere (SHA-256). Nada foi instalado."
        return 4
    fi
    extrair "$RUN" "$DEB_MEMBRO" "$DEB"
    if ! confere "$DEB" "$DEB_SHA256"; then
        echo "O pacote do Warsaw não confere (SHA-256). Nada foi instalado."
        return 4
    fi
    chmod 644 "$DEB"

    echo "Instalando o Warsaw $DEB_VERSAO..."
    # O postinst registra o aceite da licença a partir do /tmp/EULA
    touch /tmp/EULA
    DEBIAN_FRONTEND=noninteractive apt-get install -y -o DPkg::Lock::Timeout=300 \
        --allow-downgrades "$DEB"
    rm -f /tmp/EULA
    mkdir -p "$(dirname "$EULA")"
    touch "$EULA"
    echo "Licença aceita registrada em $EULA"

    systemctl daemon-reload
    systemctl enable warsaw.service
    systemctl restart warsaw.service

    # Quem pediu a instalação: atalhos e módulo dele já, sem esperar o próximo login
    QUEM="${PKEXEC_UID:-}"
    if [ -n "$QUEM" ] && [ "$QUEM" != 0 ] && QUEM=$(id -nu "$QUEM" 2>/dev/null); then
        echo "Preparando os navegadores de $QUEM"
        runuser -u "$QUEM" -- "$USUARIO_SCRIPT" --agora || true
    fi
    # O "warsaw start" do root sobe o módulo de cada usuário com sessão aberta, com o
    # DISPLAY dele; com o certificado gravado nos perfis que já existem
    /usr/bin/warsaw start || true
    echo "Warsaw instalado. Os outros usuários recebem os ajustes no próximo login."
}

situacao() {
    local V
    V=$(dpkg-query -W -f='${Status}|${Version}' warsaw 2>/dev/null || true)
    case "$V" in
        "install ok installed|"*) echo "INSTALADO|${V#*|}" ;;
        *) echo "INSTALADO|" ;;
    esac
    echo "TESTADA|$DEB_VERSAO"
    echo "SERVICO|$(systemctl is-active warsaw.service 2>/dev/null || true)"
    if ss -ltnH 'sport = :30900' 2>/dev/null | grep -q .; then echo "PORTA|1"; else echo "PORTA|0"; fi
    if pgrep -u "$(id -u)" -fx "$CORE" >/dev/null 2>&1; then echo "USUARIO|1"; else echo "USUARIO|0"; fi
    [ -f "$EULA" ] && echo "LICENCA|1" || echo "LICENCA|0"
}

##########
## MAIN ##
##########
case "${1:-}" in
    --situacao) situacao ;;
    --licenca)
        [ -n "${2:-}" ] || { echo "Uso: $0 --licenca <pasta>"; exit 1; }
        licenca "$2" ;;
    --instalar)
        [ -n "${2:-}" ] && [ -f "$2" ] || { echo "Uso: $0 --instalar <$RUN_NOME>"; exit 1; }
        if [ "$EUID" -ne 0 ]; then
            echo "Este script precisa ser executado como root."
            exit 1
        fi
        mkdir -p "$(dirname "$LOG")"
        exec > >(tee -a "$LOG") 2>&1
        echo "===== $(date) - versão $SCRIPT_VERSION ====="
        instalar "$2" ;;
    *) echo "Uso: $0 --situacao | --licenca <pasta> | --instalar <$RUN_NOME>"; exit 1 ;;
esac
