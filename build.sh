#!/usr/bin/env bash

# Gera a ISO Xubuntu SEDUC a partir da ISO anterior:
#   1. extrai casper/minimal.squashfs
#   2. aplica overlay/ (arquivos SEDUC) por cima
#   3. remove config/arquivos-remover.txt e config/pacotes-remover.txt,
#      instala config/pacotes-instalar.txt e debs/*.deb no chroot
#   4. recria o squashfs e troca só os arquivos alterados na ISO,
#      reaproveitando o boot (BIOS/UEFI) da ISO original
#
# Uso: sudo ./build.sh [ISO_BASE] [VERSAO]
#      sudo RETOMAR=1 ./build.sh   refaz só do passo 4 em diante, usando o
#                                  work/build/rootfs da última compilação

set -euo pipefail

#####################
## VARIABLE GLOBAL ##
#####################
PROJETO="$(cd "$(dirname "$(readlink -f "$0")")" && pwd)"
VERSAO="${2:-$(cat "$PROJETO/overlay/usr/local/seduc/version")}"

# Base: a ISO compilada mais nova em out/ (outra versão que não a desta compilação);
# sem nenhuma, a base/xubuntu-seduc-26.04-v1.3-1-amd64.iso
iso_base_padrao() {
    local MAIS_NOVA
    MAIS_NOVA=$(find "$PROJETO/out" -maxdepth 1 -name 'xubuntu-seduc-26.04-v*-amd64.iso' \
        ! -name "xubuntu-seduc-26.04-v${VERSAO}-amd64.iso" -printf '%f\n' 2>/dev/null | sort -V | tail -1)
    if [[ -n "$MAIS_NOVA" ]]; then
        echo "$PROJETO/out/$MAIS_NOVA"
    else
        echo "$PROJETO/base/xubuntu-seduc-26.04-v1.3-1-amd64.iso"
    fi
}
ISO_BASE="${1:-$(iso_base_padrao)}"

OVERLAY="$PROJETO/overlay"
PACOTES="$PROJETO/config/pacotes-instalar.txt"
PACOTES_REMOVER="$PROJETO/config/pacotes-remover.txt"
# Infraestrutura do Xubuntu completo, sem programas novos no menu
PACOTES_BASE="$PROJETO/config/pacotes-base-xubuntu.txt"
ARQUIVOS_REMOVER="$PROJETO/config/arquivos-remover.txt"
# Chave pública (gpg --export, binária) que assina o seduc_setup.sh no GitHub
CHAVE_ATUALIZADOR="$PROJETO/config/seduc-updates.gpg"
# Chave do repositório do NetMonitor; o pacote instala a própria cópia e o .sources
CHAVE_NETMONITOR="$PROJETO/config/fladnernetworks-archive-keyring.gpg"
DEBS="$PROJETO/debs"
INSTALADORES="$DEBS/instaladores"
# Arquivos que substituem os da ISO no mesmo caminho (ex.: iso/boot/grub/grub.cfg)
ISO_ARQUIVOS="$PROJETO/iso"
BUILD="$PROJETO/work/build"
ROOTFS="$BUILD/rootfs"
CASPER="$BUILD/casper"
SAIDA="$PROJETO/out"
ISO_NOVA="$SAIDA/xubuntu-seduc-26.04-v${VERSAO}-amd64.iso"
VOLID="Xubuntu SEDUC 26.04 v${VERSAO}"

#########
## LOG ##
#########
log() {
    echo -e "\n[BUILD] $(date '+%T') - $*"
}

erro() {
    echo "[ERRO] $*" >&2
    exit 1
}

###############
## FUNCTIONS ##
###############

check_requisitos() {
    [[ $EUID -eq 0 ]] || erro "Execute com sudo: sudo $0"
    [[ -f "$ISO_BASE" ]] || erro "ISO base não encontrada: $ISO_BASE"
    [[ -f "$CHAVE_NETMONITOR" ]] || erro "Chave do NetMonitor não encontrada: $CHAVE_NETMONITOR"

    local CMD
    for CMD in xorriso unsquashfs mksquashfs rsync chroot md5sum; do
        command -v "$CMD" >/dev/null || erro "Comando ausente: $CMD"
    done

    [[ -e "$ISO_NOVA" ]] && erro "ISO de saída já existe: $ISO_NOVA"
    return 0
}

# Desmonta tudo que estiver montado dentro do rootfs (também em caso de erro)
desmontar_chroot() {
    local PONTO
    [[ -d "$ROOTFS" ]] || return 0

    for PONTO in $(findmnt -rn -o TARGET | grep -F "$ROOTFS/" | sort -r); do
        umount -l "$PONTO" || true
    done
}

limpar_chroot() {
    desmontar_chroot
    rm -f "$ROOTFS/usr/sbin/policy-rc.d"
    rm -f "$ROOTFS/etc/apt/sources.list.d/seduc-build-netmonitor.sources" \
          "$ROOTFS/etc/apt/seduc-build-netmonitor.gpg"
    if [[ -e "$ROOTFS/etc/resolv.conf.seduc-build" || -L "$ROOTFS/etc/resolv.conf.seduc-build" ]]; then
        rm -f "$ROOTFS/etc/resolv.conf"
        mv -f "$ROOTFS/etc/resolv.conf.seduc-build" "$ROOTFS/etc/resolv.conf"
    fi
    # cdrom.sources é usado pelo instalador no modo live: volta para a imagem
    if [[ -e "$ROOTFS/etc/apt/cdrom.sources.seduc-build" ]]; then
        mv -f "$ROOTFS/etc/apt/cdrom.sources.seduc-build" "$ROOTFS/etc/apt/sources.list.d/cdrom.sources"
    fi
}

extrair() {
    log "Preparando diretório de build"
    desmontar_chroot
    rm -rf "${BUILD:?}"
    mkdir -p "$CASPER" "$SAIDA"

    log "Extraindo casper e md5sum.txt da ISO base"
    xorriso -osirrox on -indev "$ISO_BASE" \
        -extract /casper/minimal.squashfs "$CASPER/minimal.squashfs" \
        -extract /casper/install-sources.yaml "$CASPER/install-sources.yaml" \
        -extract /md5sum.txt "$BUILD/md5sum.txt" \
        -extract /.disk/info "$BUILD/info"
    chmod u+w "$CASPER"/* "$BUILD/md5sum.txt" "$BUILD/info"

    log "Descompactando minimal.squashfs (demora)"
    unsquashfs -d "$ROOTFS" "$CASPER/minimal.squashfs"
    rm -f "$CASPER/minimal.squashfs"
}

aplicar_overlay() {
    log "Aplicando overlay/"
    rsync -a --chown=root:root --chmod=go-w "$OVERLAY/" "$ROOTFS/"

    # Scripts executados como root: só root pode alterar (o overlay vem do Git com o usuário)
    local SEDUC="$ROOTFS/usr/local/seduc"
    chown -R root:root "$SEDUC"
    find "$SEDUC" -type d -exec chmod 755 {} +
    find "$SEDUC" -type f -exec chmod 644 {} +
    chmod 755 "$SEDUC"/scripts/*.sh

    # Instaladores dos tokens e assinadores usados pelo painel_tokens.sh (debs/instaladores)
    if compgen -G "$INSTALADORES/*" >/dev/null; then
        install -d -m 755 "$SEDUC/instaladores"
        install -m 644 "$INSTALADORES"/* "$SEDUC/instaladores/"
    else
        log "AVISO: $INSTALADORES vazio; o painel de tokens vai baixar tudo da internet"
    fi

    # Logs e flags continuam graváveis pelo administrador (grupo adm), que roda o welcome
    chown root:adm "$SEDUC/logs" "$SEDUC/flags"
    chmod 2775 "$SEDUC/logs" "$SEDUC/flags"

    # Chave pública que valida as atualizações do seduc_setup.sh vindas do GitHub
    if [[ -s "$CHAVE_ATUALIZADOR" ]]; then
        install -D -o root -g root -m 644 "$CHAVE_ATUALIZADOR" "$SEDUC/keys/seduc-updates.gpg"
    else
        log "AVISO: $CHAVE_ATUALIZADOR ausente; o seduc_setup.sh não vai se atualizar"
    fi

    # Data da compilação mostrada em "Informações do Sistema"
    sed -i "s|^BUILD=.*|BUILD=\"$(date +%d/%m/%Y)\"|" "$SEDUC/scripts/about_system.sh"

    local ARQ
    while read -r ARQ; do
        log "Removendo arquivo: $ARQ"
        rm -f "${ROOTFS:?}$ARQ"
    done < <(sed 's/#.*//; s/[[:space:]]//g; /^$/d' "$ARQUIVOS_REMOVER")

    # Tema do Plymouth "aluno" da base: não é o padrão e estava incompleto (a lista
    # acima só apaga arquivos)
    log "Removendo o tema aluno do Plymouth"
    rm -rf "${ROOTFS:?}/usr/share/plymouth/themes/aluno"
}

# Atalhos de programa que aparecem no menu (nome do .desktop)
atalhos_visiveis() {
    local A
    for A in "$ROOTFS"/usr/share/applications/*.desktop; do
        if grep -q '^Type=Application' "$A" && ! grep -qiE '^(NoDisplay|Hidden)=true' "$A"; then
            basename "$A"
        fi
    done
    return 0
}

# Só os programas da ISO aparecem no menu: um atalho novo de pacote que não está
# em pacotes-instalar.txt nem em debs/ (base do Xubuntu, dependências, atualizações)
# fica oculto por uma cópia com NoDisplay=true em /usr/local/share/applications
ocultar_atalhos_novos() {
    local ANTES="$1" PERMITIDOS="$2" A DONO DESTINO
    while read -r A; do
        grep -qxF "$A" "$ANTES" && continue
        DONO=$(chroot "$ROOTFS" dpkg -S "/usr/share/applications/$A" 2>/dev/null | head -1 | cut -d: -f1 || true)
        if [[ -n "$DONO" ]] && grep -qxF "$DONO" "$PERMITIDOS"; then
            log "Atalho novo mantido: $A ($DONO)"
            continue
        fi
        DESTINO="$ROOTFS/usr/local/share/applications/$A"
        if [[ -e "$DESTINO" ]]; then
            log "AVISO: atalho novo $A (${DONO:-sem pacote}) não ocultado: $DESTINO já existe"
            continue
        fi
        install -d -m 755 "$(dirname "$DESTINO")"
        sed -e '/^NoDisplay=/d' -e '/^\[Desktop Entry\]/a NoDisplay=true' \
            "$ROOTFS/usr/share/applications/$A" > "$DESTINO"
        chmod 644 "$DESTINO"
        log "Atalho oculto: $A (${DONO:-sem pacote})"
    done < <(atalhos_visiveis)
}

instalar_pacotes() {
    local LISTA=() LISTA_BASE=() DEBS_LISTA=()

    mapfile -t LISTA < <(sed 's/#.*//; s/[[:space:]]//g; /^$/d' "$PACOTES")
    mapfile -t LISTA_BASE < <(sed 's/#.*//; s/[[:space:]]//g; /^$/d' "$PACOTES_BASE")
    shopt -s nullglob
    DEBS_LISTA=("$DEBS"/*.deb)
    shopt -u nullglob

    if [[ ${#LISTA[@]} -eq 0 && ${#LISTA_BASE[@]} -eq 0 && ${#DEBS_LISTA[@]} -eq 0 ]]; then
        log "Nenhum pacote para instalar"
        return 0
    fi

    log "Preparando chroot"
    mount --bind /dev "$ROOTFS/dev"
    mount --bind /dev/pts "$ROOTFS/dev/pts"
    mount -t proc proc "$ROOTFS/proc"
    mount -t sysfs sysfs "$ROOTFS/sys"
    mount -t tmpfs tmpfs "$ROOTFS/run"

    # DNS do host durante o build; o original volta em limpar_chroot
    mv -f "$ROOTFS/etc/resolv.conf" "$ROOTFS/etc/resolv.conf.seduc-build"
    cp -L /etc/resolv.conf "$ROOTFS/etc/resolv.conf"

    # Não iniciar serviços dentro do chroot
    printf '#!/bin/sh\nexit 101\n' > "$ROOTFS/usr/sbin/policy-rc.d"
    chmod 755 "$ROOTFS/usr/sbin/policy-rc.d"

    # O repositório file:///cdrom só existe com a ISO montada (modo live)
    if [[ -e "$ROOTFS/etc/apt/sources.list.d/cdrom.sources" ]]; then
        mv -f "$ROOTFS/etc/apt/sources.list.d/cdrom.sources" "$ROOTFS/etc/apt/cdrom.sources.seduc-build"
    fi

    # Repositório do NetMonitor só para o build. Nome diferente do arquivo do
    # pacote, que instala o próprio .sources e a chave como conffiles. Com a base
    # já SEDUC o pacote está lá: os dois juntos o apt recusa (Signed-By conflitante)
    if [[ ! -f "$ROOTFS/etc/apt/sources.list.d/fladnernetworks-netmonitor.sources" ]]; then
        install -m 644 "$CHAVE_NETMONITOR" "$ROOTFS/etc/apt/seduc-build-netmonitor.gpg"
        printf '%s\n' \
            'Types: deb' \
            'URIs: https://apt.fladnernetworks.com.br' \
            'Suites: stable' \
            'Components: main' \
            'Architectures: amd64' \
            'Signed-By: /etc/apt/seduc-build-netmonitor.gpg' \
            > "$ROOTFS/etc/apt/sources.list.d/seduc-build-netmonitor.sources"
    fi

    local CHROOT_DEBS=()
    if [[ ${#DEBS_LISTA[@]} -gt 0 ]]; then
        mkdir -p "$ROOTFS/tmp/seduc-debs"
        cp "${DEBS_LISTA[@]}" "$ROOTFS/tmp/seduc-debs/"
        local D
        for D in "${DEBS_LISTA[@]}"; do
            CHROOT_DEBS+=("/tmp/seduc-debs/$(basename "$D")")
        done
    fi

    # Pacotes :i386 (wine32 do SIGE) precisam da arquitetura antes do update
    if printf '%s\n' "${LISTA[@]}" | grep -q ':i386$'; then
        chroot "$ROOTFS" dpkg --add-architecture i386
    fi

    chroot "$ROOTFS" /usr/bin/env DEBIAN_FRONTEND=noninteractive LC_ALL=C.UTF-8 \
        apt-get update

    # Remove só os pacotes da lista que estão instalados
    local REMOVER=() P
    while read -r P; do
        if chroot "$ROOTFS" dpkg-query -W -f='${db:Status-Abbrev}' "$P" 2>/dev/null | grep -q '^ii'; then
            REMOVER+=("$P")
        fi
    done < <(sed 's/#.*//; s/[[:space:]]//g; /^$/d' "$PACOTES_REMOVER")

    if [[ ${#REMOVER[@]} -gt 0 ]]; then
        log "Removendo: ${REMOVER[*]}"
        chroot "$ROOTFS" /usr/bin/env DEBIAN_FRONTEND=noninteractive LC_ALL=C.UTF-8 \
            apt-get purge -y "${REMOVER[@]}"
    fi

    # Pacotes que podem trazer atalho novo para o menu: os da lista e os de debs/
    local ATALHOS_ANTES="$BUILD/atalhos-antes.txt" ATALHOS_PERMITIDOS="$BUILD/atalhos-permitidos.txt"
    atalhos_visiveis > "$ATALHOS_ANTES"
    {
        printf '%s\n' "${LISTA[@]}" | sed 's/:.*//'
        for D in "${DEBS_LISTA[@]}"; do dpkg-deb -f "$D" Package; done
    } > "$ATALHOS_PERMITIDOS"

    log "Instalando: ${LISTA[*]} ${LISTA_BASE[*]} ${CHROOT_DEBS[*]}"
    chroot "$ROOTFS" /usr/bin/env DEBIAN_FRONTEND=noninteractive LC_ALL=C.UTF-8 \
        apt-get install -y --no-install-recommends "${LISTA[@]}" "${LISTA_BASE[@]}" "${CHROOT_DEBS[@]}"

    # O pacote do NetMonitor traz o próprio .sources para o mesmo repositório:
    # com o temporário junto o apt recusa (Signed-By conflitante)
    if [[ -f "$ROOTFS/etc/apt/sources.list.d/fladnernetworks-netmonitor.sources" ]]; then
        rm -f "$ROOTFS/etc/apt/sources.list.d/seduc-build-netmonitor.sources" \
              "$ROOTFS/etc/apt/seduc-build-netmonitor.gpg"
    fi

    # Atualiza tudo para a versão mais nova dos repositórios. O kernel fica:
    # o vmlinuz/initrd da ISO precisam bater com os módulos do squashfs.
    # Arquivos de configuração alterados pelo overlay são mantidos (confold).
    local KERNEL=() K
    for K in linux-generic linux-image-generic linux-headers-generic; do
        if chroot "$ROOTFS" dpkg-query -W -f='${db:Status-Abbrev}' "$K" 2>/dev/null | grep -q '^ii'; then
            KERNEL+=("$K")
        fi
    done
    [[ ${#KERNEL[@]} -gt 0 ]] && chroot "$ROOTFS" apt-mark hold "${KERNEL[@]}"
    log "Atualizando todos os pacotes (kernel mantido: ${KERNEL[*]})"
    chroot "$ROOTFS" /usr/bin/env DEBIAN_FRONTEND=noninteractive LC_ALL=C.UTF-8 \
        apt-get full-upgrade -y \
        -o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold
    [[ ${#KERNEL[@]} -gt 0 ]] && chroot "$ROOTFS" apt-mark unhold "${KERNEL[@]}"
    chroot "$ROOTFS" apt-get clean

    # Certificados de usr/local/share/ca-certificates (proxy SEDUC) no console
    chroot "$ROOTFS" update-ca-certificates

    # Atualização automática pelo seduc-atualizar.timer (overlay): o apt-daily e o
    # unattended-upgrades ficam desligados para não disputarem o apt
    chroot "$ROOTFS" systemctl disable apt-daily.timer apt-daily-upgrade.timer || true

    # Active Directory: winbind, login do domínio e pam_mount só ligam no ingresso
    # (painel_ad.sh); antes disso não podem atrasar o login dos usuários locais
    chroot "$ROOTFS" systemctl disable winbind.service || true
    chroot "$ROOTFS" /usr/bin/env DEBIAN_FRONTEND=noninteractive \
        pam-auth-update --remove winbind libpam-mount \
        || log "AVISO: pam-auth-update --remove winbind libpam-mount falhou"
    sed -i -E '/^(passwd|group):/ s/[[:space:]]+winbind//g' "$ROOTFS/etc/nsswitch.conf"

    # O com.google.Chrome.desktop do pacote vem oculto (NoDisplay=true)
    "$OVERLAY/usr/local/seduc/scripts/atalho_chrome.sh" "$ROOTFS"

    ocultar_atalhos_novos "$ATALHOS_ANTES" "$ATALHOS_PERMITIDOS"
    rm -f "$ATALHOS_ANTES" "$ATALHOS_PERMITIDOS"

    # A imagem é clonada em todas as máquinas: nenhuma identidade pode ir junto
    rm -f "$ROOTFS"/etc/netmonitor-agent/{installation-id,token,config.json}
    rm -rf "$ROOTFS"/root/.config/rustdesk

    # Temporários: os .deb extras copiados para o chroot e o que o apt deixar
    find "$ROOTFS/tmp" "$ROOTFS/var/tmp" -mindepth 1 -delete
    rm -rf "$ROOTFS"/var/lib/apt/lists/*
    limpar_chroot
}

gerar_casper() {
    log "Gerando manifest e tamanho"
    chroot "$ROOTFS" dpkg-query -W --showformat='${Package} ${Version}\n' \
        > "$CASPER/minimal.manifest"
    cp "$CASPER/minimal.manifest" "$CASPER/minimal.manifest.full"

    local TAMANHO
    TAMANHO=$(du -sx --block-size=1 "$ROOTFS" | cut -f1)
    echo "$TAMANHO" > "$CASPER/minimal.size"
    sed -i "s/^\([[:space:]]*size:\).*/\1 $TAMANHO/" "$CASPER/install-sources.yaml"

    # Idempotente: o RETOMAR=1 passa aqui de novo
    sed -i -E "s/( - SEDUC v[^ ]+)* - Release / - SEDUC v${VERSAO} - Release /" "$BUILD/info"

    compactar
}

# O mksquashfs às vezes para com "xz uncompress failed with error code 9" num ponto
# diferente a cada vez (provável falha de memória do computador do build). Repete até
# dar certo; cada imagem gerada é descompactada inteira para conferir todos os blocos
# antes de seguir para a ISO. Outra falha (disco cheio, por exemplo) encerra o build.
ERRO_XZ='uncompress|decompress|corrupt|failed to read|read_block|read_fs_bytes'
compactar() {
    local TENTATIVA=0 SAIDA="$CASPER/minimal.squashfs" CONFERE="$BUILD/sqconfere"
    local SQLOG="$BUILD/mksquashfs.log"
    while true; do
        TENTATIVA=$((TENTATIVA + 1))
        log "Compactando minimal.squashfs (xz, demora bastante) - tentativa $TENTATIVA"
        if ! mksquashfs "$ROOTFS" "$SAIDA" -noappend -comp xz -Xbcj x86 -b 1M 2>&1 | tee "$SQLOG"; then
            if ! grep -qiE "$ERRO_XZ" "$SQLOG"; then
                rm -f "$SAIDA"
                log "ERRO: a compactação falhou por outro motivo (veja acima): build encerrado"
                exit 1
            fi
            log "AVISO: a compactação falhou na tentativa $TENTATIVA (xz): tentando de novo"
            continue
        fi
        rm -f "$SQLOG"
        log "Conferindo a imagem (descompacta todos os blocos)"
        rm -rf "$CONFERE"
        # O código de saída do unsquashfs também acusa avisos sem importância (xattr):
        # só conta como falha um erro de leitura ou descompactação dos dados
        unsquashfs -n -q -d "$CONFERE" "$SAIDA" > "$CONFERE.log" 2>&1 || true
        rm -rf "$CONFERE"
        if ! grep -qiE "$ERRO_XZ" "$CONFERE.log"; then
            rm -f "$CONFERE.log"
            log "Imagem conferida (tentativa $TENTATIVA)"
            return 0
        fi
        grep -iE "$ERRO_XZ" "$CONFERE.log" | head -5
        rm -f "$CONFERE.log"
        log "AVISO: a imagem gerada na tentativa $TENTATIVA não descompacta: tentando de novo"
    done
}

# Tela do boot da ISO (live e instalador) com o Plymouth da SEDUC. O casper/initrd é o
# da ISO base sem nenhuma mudança, com um cpio a mais no fim: o kernel desempacota um
# depois do outro, e o do fim traz o tema seduc (o mesmo do sistema instalado, que gera
# o próprio initrd) e o plymouthd.conf com Theme=seduc, que vale mais que o
# default.plymouth (xubuntu-logo) do initrd. Sem o tema no rootfs, fica o original.
initrd_seduc() {
    local TEMA="$ROOTFS/usr/share/plymouth/themes/seduc" EXTRA="$BUILD/initrd-seduc" TAM
    log "Gerando casper/initrd com o Plymouth da SEDUC"
    rm -f "$CASPER/initrd"
    xorriso -osirrox on -indev "$ISO_BASE" -extract /casper/initrd "$CASPER/initrd" >/dev/null 2>&1
    chmod 644 "$CASPER/initrd"
    if [[ ! -f "$TEMA/seduc.plymouth" ]]; then
        log "AVISO: sem o tema seduc em $TEMA: casper/initrd original"
        return 0
    fi
    # Base já compilada com esta etapa: o cpio do tema já está no fim
    if tail -c 2000000 "$CASPER/initrd" | grep -aq '^Theme=seduc$'; then
        log "casper/initrd da base já tem o Plymouth da SEDUC"
        return 0
    fi
    rm -rf "$EXTRA"
    mkdir -p "$EXTRA/usr/share/plymouth/themes" "$EXTRA/etc/plymouth"
    cp -a "$TEMA" "$EXTRA/usr/share/plymouth/themes/seduc"
    printf '%s\n' "# SEDUC: tema do boot da ISO (build.sh)" "[Daemon]" "Theme=seduc" \
        > "$EXTRA/etc/plymouth/plymouthd.conf"
    # Cada cpio começa alinhado em 4 bytes; o kernel pula os zeros entre eles
    TAM=$(stat -c %s "$CASPER/initrd")
    head -c $(( (4 - TAM % 4) % 4 )) /dev/zero >> "$CASPER/initrd"
    (cd "$EXTRA" && find . -mindepth 1 -printf '%P\n' | sort | cpio -o -H newc -R 0:0 --quiet) \
        >> "$CASPER/initrd"
    rm -rf "$EXTRA"
}

# Caminhos relativos dos arquivos em iso/
lista_iso_arquivos() {
    [[ -d "$ISO_ARQUIVOS" ]] || return 0
    (cd "$ISO_ARQUIVOS" && find . -type f -printf '%P\n' | sort)
}

atualizar_md5() {
    log "Atualizando md5sum.txt"
    local ARQ SOMA
    for ARQ in minimal.squashfs minimal.manifest minimal.manifest.full minimal.size install-sources.yaml initrd; do
        SOMA=$(md5sum "$CASPER/$ARQ" | cut -d' ' -f1)
        sed -i "s|^[0-9a-f]\{32\}  \./casper/$ARQ\$|$SOMA  ./casper/$ARQ|" "$BUILD/md5sum.txt"
    done
    SOMA=$(md5sum "$BUILD/info" | cut -d' ' -f1)
    sed -i "s|^[0-9a-f]\{32\}  \./\.disk/info\$|$SOMA  ./.disk/info|" "$BUILD/md5sum.txt"
    while IFS= read -r ARQ; do
        SOMA=$(md5sum "$ISO_ARQUIVOS/$ARQ" | cut -d' ' -f1)
        sed -i "s|^[0-9a-f]\{32\}  \./${ARQ//./\\.}\$|$SOMA  ./$ARQ|" "$BUILD/md5sum.txt"
    done < <(lista_iso_arquivos)
}

gerar_iso() {
    log "Gerando $ISO_NOVA"
    local MAPS=() ARQ
    for ARQ in minimal.squashfs minimal.manifest minimal.manifest.full minimal.size install-sources.yaml initrd; do
        MAPS+=(-map "$CASPER/$ARQ" "/casper/$ARQ")
    done
    while IFS= read -r ARQ; do
        MAPS+=(-map "$ISO_ARQUIVOS/$ARQ" "/$ARQ")
    done < <(lista_iso_arquivos)

    xorriso -indev "$ISO_BASE" -outdev "$ISO_NOVA" \
        -volid "$VOLID" \
        "${MAPS[@]}" \
        -map "$BUILD/info" /.disk/info \
        -map "$BUILD/md5sum.txt" /md5sum.txt \
        -boot_image any replay

    (cd "$SAIDA" && sha256sum "$(basename "$ISO_NOVA")" > "$(basename "$ISO_NOVA").sha256")
    # out/ fica com quem chamou o sudo, para poder apagar/mover a ISO sem root
    chown -R "${SUDO_UID:-0}:${SUDO_GID:-0}" "$SAIDA"
    log "Pronto: $ISO_NOVA"
}

##########
## MAIN ##
##########
trap limpar_chroot EXIT

check_requisitos
if [[ "${RETOMAR:-0}" == "1" ]]; then
    if [[ ! -x "$ROOTFS/usr/bin/dpkg" || ! -f "$CASPER/install-sources.yaml" ]]; then
        log "ERRO: RETOMAR=1 sem rootfs pronto em $BUILD. Rode sem RETOMAR."
        exit 1
    fi
    log "Retomando com o rootfs existente (sem extrair, overlay nem pacotes)"
else
    extrair
    aplicar_overlay
    instalar_pacotes
fi
gerar_casper
initrd_seduc
atualizar_md5
gerar_iso
