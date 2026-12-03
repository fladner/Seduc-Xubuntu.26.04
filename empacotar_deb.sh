#!/usr/bin/env bash

# Gera out/seduc-ad-sige_<versão>_amd64.deb para os sabores do Ubuntu 26.04, com
# os mesmos arquivos de AD, impressoras e SIGE que a ISO leva em overlay/.
# Uso: ./empacotar_deb.sh   (não precisa de root; veja pacote/LEIAME.txt)

set -euo pipefail

#####################
## VARIABLE GLOBAL ##
#####################
PROJETO="$(cd "$(dirname "$(readlink -f "$0")")" && pwd)"
OVERLAY="$PROJETO/overlay"
MODELOS="$PROJETO/pacote"
INSTALADORES="$PROJETO/debs/instaladores"
SAIDA="$PROJETO/out"
VERSAO="$(cat "$OVERLAY/usr/local/seduc/version")"
DEB="$SAIDA/seduc-ad-sige_${VERSAO}_amd64.deb"

SCRIPTS=(painel_ad.sh ingressar_ad.sh lista_login_ad.sh aviso_tela.sh painel_impressora_ad.sh instalar_impressora_ad.sh sige.sh sige_remoto.sh)
ICONES=(sige.png sige-remoto.png)
# Atalhos do menu: AD e impressoras abrem na Central do Suporte em web (pacote
# seduc-central-suporte); os do SIGE são os mesmos da ISO
ATALHOS=(sige sige-remoto)
ATALHOS_CENTRAL=(central-suporte painel_ad painel_impressora_ad)
# Itens da Central: os da ISO que o pacote leva e os do SIGE (pacote/central.d)
ITENS_CENTRAL=(30-active-directory 40-impressoras)
# Fora do Git: o sige.conf tem os endereços e o orant_work.tar.gz é o Oracle Forms
SIGE=(orant_work.tar.gz sige.conf)

##########
## MAIN ##
##########
for ARQ in "${SIGE[@]}"; do
    [[ -r "$INSTALADORES/$ARQ" ]] || { echo "Não encontrado: $INSTALADORES/$ARQ" >&2; exit 1; }
done

RAIZ="$(mktemp -d)"
trap 'rm -rf "$RAIZ"' EXIT
SEDUC="$RAIZ/usr/local/seduc"

for ARQ in "${SCRIPTS[@]}"; do
    install -D -m 755 "$OVERLAY/usr/local/seduc/scripts/$ARQ" "$SEDUC/scripts/$ARQ"
done
for ARQ in "${ICONES[@]}"; do
    install -D -m 644 "$OVERLAY/usr/local/seduc/icones/$ARQ" "$SEDUC/icones/$ARQ"
done
for ARQ in "$OVERLAY"/usr/local/seduc/ad/*; do
    install -D -m 644 "$ARQ" "$SEDUC/ad/$(basename "$ARQ")"
done
for ARQ in "${SIGE[@]}"; do
    install -D -m 644 "$INSTALADORES/$ARQ" "$SEDUC/instaladores/$ARQ"
done
for ARQ in "${ATALHOS[@]}"; do
    install -D -m 644 "$OVERLAY/usr/local/share/applications/$ARQ.desktop" \
        "$RAIZ/usr/local/share/applications/$ARQ.desktop"
done
for ARQ in "${ATALHOS_CENTRAL[@]}"; do
    install -D -m 644 "$MODELOS/applications/$ARQ.desktop" "$RAIZ/usr/local/share/applications/$ARQ.desktop"
done
for ARQ in "${ITENS_CENTRAL[@]}"; do
    install -D -m 644 "$OVERLAY/usr/local/seduc/central.d/$ARQ.desktop" "$SEDUC/central.d/$ARQ.desktop"
done
for ARQ in "$MODELOS"/central.d/*.desktop; do
    install -D -m 644 "$ARQ" "$SEDUC/central.d/$(basename "$ARQ")"
done
# Papel de parede do domínio (AvisoTela) no login dos usuários do AD
install -D -m 644 "$OVERLAY/etc/xdg/autostart/seduc-aviso-tela.desktop" "$RAIZ/etc/xdg/autostart/seduc-aviso-tela.desktop"
# Winbind no boot: espera a rede e refaz a conexão com o domínio (login do AD)
install -D -m 644 "$OVERLAY/etc/systemd/system/winbind.service.d/seduc-conexao.conf" \
    "$RAIZ/etc/systemd/system/winbind.service.d/seduc-conexao.conf"
install -D -m 644 "$MODELOS/seduc-logo.png" "$RAIZ/usr/share/pixmaps/seduc-logo.png"
# Usuários do AD montam os discos internos e os USB sem a senha do administrador
install -D -m 644 "$OVERLAY/usr/share/polkit-1/rules.d/60-seduc-ad.rules" \
    "$RAIZ/usr/share/polkit-1/rules.d/60-seduc-ad.rules"
install -D -m 644 "$OVERLAY/usr/share/polkit-1/actions/br.gov.ce.seduc.impressora-ad.policy" \
    "$RAIZ/usr/share/polkit-1/actions/br.gov.ce.seduc.impressora-ad.policy"
install -D -m 644 "$MODELOS/seduc.menu" "$RAIZ/etc/xdg/menus/applications-merged/seduc.menu"
install -D -m 644 "$MODELOS/seduc.directory" "$RAIZ/usr/share/desktop-directories/seduc.directory"

TAMANHO="$(du -sk "$RAIZ" | cut -f1)"
install -d -m 755 "$RAIZ/DEBIAN"
sed -e "s/@VERSAO@/$VERSAO/" -e "s/@TAMANHO@/$TAMANHO/" "$MODELOS/control" > "$RAIZ/DEBIAN/control"
install -m 755 "$MODELOS/postinst" "$MODELOS/prerm" "$MODELOS/postrm" "$RAIZ/DEBIAN/"
chmod -R go-w "$RAIZ"
chmod 755 "$RAIZ"

mkdir -p "$SAIDA"
dpkg-deb --root-owner-group --build "$RAIZ" "$DEB"
ls -lh "$DEB"
