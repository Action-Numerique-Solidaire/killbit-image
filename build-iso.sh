#!/usr/bin/env bash
# Construit une ISO live hybride BIOS + UEFI embarquant killbit, ses prérequis
# d'exécution et un environnement graphique minimal.
#
# Base : Debian 13 (trixie). Deux raisons, toutes deux vérifiées :
#   - killbit exige GLIBC_2.38 ; trixie fournit 2.41. Une base Ubuntu 22.04
#     (2.35) ne conviendrait pas.
#   - sur Ubuntu 24.04, firefox et chromium ne sont que des paquets de
#     transition vers des snaps, inutilisables dans un debootstrap. Debian
#     fournit de vrais .deb.
#
# Usage : sudo ./build-iso.sh [chemin-de-sortie.iso]
set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
OVERLAY_SRC="$SCRIPT_DIR/overlay"

WORK_ROOT="${KILLBIT_ISO_WORK:-/srv/killbit-iso-build}"
CHROOT="$WORK_ROOT/chroot"
ISO_STAGE="$WORK_ROOT/iso"
DISTRO="${KILLBIT_DISTRO:-trixie}"
MIRROR="${KILLBIT_MIRROR:-http://deb.debian.org/debian}"
# Une seule image, un seul front : le front ncurses (dialog). Trois ecrans par
# poste — la configuration du poste (dont la licence Windows du firmware), la
# saisie de l'identifiant, puis un recapitulatif a VALIDER. killbit est ensuite
# lance avec --yes et ne pose plus aucune question : cette validation est donc
# la seule de l'image, et rien ne part tout seul.
#
# Il y a eu deux images jusqu'a la v0.2.0, l'une guidee et l'autre rendant
# simplement un shell. Elles ne differaient que par ce qui s'executait sur
# tty1, pour deux ISO a telecharger, deux constructions a tester et une
# question de plus a l'atelier. Le shell n'a pas disparu pour autant : il
# reste accessible DANS cette image, par Ctrl+Alt+F2 (console deja connectee
# en root), par Echap sur l'ecran de saisie, et par « Shell » en fin de
# passage. Voir killbit-guide.sh et le bloc des consoles de secours.
DEFAULT_ISO_NAME="killbit-live.iso"
OUTPUT_ISO="${1:-$WORK_ROOT/$DEFAULT_ISO_NAME}"
VOLID="KILLBIT"

# Le binaire a ete deplace dans son depot : il etait sous « bin/killbit »
# jusqu_au 2026-12-04, il est a la racine depuis. Un 404 ici vient d_abord de
# la : verifier ou il se trouve dans r3dge/ANS-public avant de chercher plus loin.
KILLBIT_URL="${KILLBIT_URL:-https://github.com/r3dge/ANS-public/raw/refs/heads/main/killbit}"
# Empreinte attendue, optionnelle. L'URL pointe sur refs/heads/main : le binaire
# peut changer sans préavis, et on ne grave pas une image dont on ignore le
# contenu. Renseigner cette variable fige la version.
KILLBIT_SHA256="${KILLBIT_SHA256:-}"
# Environnement graphique : l'image est console seule par défaut. killbit ne
# sert aucune page d'état locale pour l'instant, et X + firefox pesaient 727 Mo
# sur les 1101 Mo installés de l'ancienne image — les deux tiers du poids pour
# une fonction qui n'a rien à afficher. Mettre cette variable à 1 réembarque X
# et firefox, SANS gestionnaire de fenêtres, le jour où cette page existera.
KILLBIT_WITH_BROWSER="${KILLBIT_WITH_BROWSER:-0}"

# Wi-Fi : micrologiciels et wpasupplicant. Actif par defaut, parce que killbit
# mesure le Wi-Fi de chaque portable et remonte le resultat au serveur ; sans
# cela il remonte une panne qui n'existe pas. Voir le bloc de paquets plus bas
# pour le detail et le cout. Mettre a 0 pour une image volontairement reduite,
# en sachant que tous les rapports porteront « wifi non operationnel ».
KILLBIT_WITH_WIFI="${KILLBIT_WITH_WIFI:-1}"

# Point de remontée des rapports. Une seule source : l'écran d'accueil et
# l'historique pré-rempli en sont tous deux dérivés, ils ne peuvent donc pas
# diverger.
KILLBIT_REPORT_URL="${KILLBIT_REPORT_URL:-https://actionnumeriquesolidaire.org}"

# Disposition clavier de la console. L'opérateur doit taper un identifiant de
# poste et une URL : sur un clavier AZERTY avec une disposition US, « / » et
# « : » ne sont pas là où il les cherche.
KILLBIT_KEYMAP="${KILLBIT_KEYMAP:-fr}"

# Construction rapide. Reprend le chroot TEL QUEL : ni apt, ni purge, ni
# regeneration de l'initramfs, ni reconstruction des chargeurs. Ne refait que
# ce qui depend de ce depot — killbit, l'overlay, les reglages — puis le
# squashfs et l'ISO.
#
# C'est le mode d'ITERATION : une correction dans overlay/, une image a tester,
# et une trentaine de secondes au lieu de deux minutes. Mesure sur ce chroot,
# niveau de squashfs identique : 155 s en complete, 36 s en rapide.
#
# Ce n'est PAS un mode de publication : l'image produite depend de l'etat du
# chroot, qui peut dater de plusieurs semaines et ne porte pas les mises a jour
# de securite parues depuis. Deux garde-fous pour qu'on ne s'y trompe pas :
#   - le script refuse de demarrer sans chroot deja construit ;
#   - /etc/killbit-image-release porte « construction=rapide », que l'ecran
#     d'accueil de l'image affiche, et que la CI refuse.
# La CI ne s'en sert jamais : elle part d'un chroot neuf a chaque fois.
KILLBIT_RAPIDE="${KILLBIT_RAPIDE:-0}"

# Compression du squashfs. zstd décompresse plusieurs fois plus vite que xz, ce
# qui raccourcit autant le démarrage chez l'opérateur que les tests d'amorçage,
# pour quelques Mo de plus. Le noyau Debian 13 déclare CONFIG_SQUASHFS_ZSTD=y,
# donc l'image reste montable (vérifié dans /boot/config-*).
SQUASHFS_COMP="${KILLBIT_SQUASHFS_COMP:-zstd}"
# Niveau zstd. Mesure sur ce chroot, blocs de 1 Mio, 8 coeurs, meme contenu a
# chaque fois :
#   22   266 Mio   75 s
#   19   266 Mio   63 s
#   18   266 Mio   52 s   <- retenu
#   17   272 Mio   36 s
#   16   277 Mio   33 s
#   15   281 Mio   20 s
#   12   282 Mio   14 s
#    9   283 Mio    9 s
# Le 22 ne rend RIEN : 0,3 Mo de moins que le 18 pour 23 s de plus, soit un
# tiers du temps de cette etape, qui est la plus longue de la construction. En
# dessous de 18 on paie en megaoctets : 6 Mo pour passer a 17, 15 Mo pour
# passer a 15. Le 18 est donc le dernier niveau gratuit, et c'est celui-la.
# KILLBIT_SQUASHFS_LEVEL=15 pour une image d'essai qu'on ne publie pas.
SQUASHFS_LEVEL="${KILLBIT_SQUASHFS_LEVEL:-18}"
# Taille de bloc du squashfs. Le defaut de mksquashfs est 128 Kio ; un bloc plus
# grand donne au compresseur une fenetre plus large, donc une image plus petite.
#
# Mesure sur ce chroot, meme contenu a chaque fois :
#   zstd 19, 128 Kio   295 067 648 octets   59 s
#   zstd 22, 128 Kio   295 051 264 octets   74 s
#   zstd 22, 1 Mio     276 103 168 octets   57 s   <- bloc retenu
#   xz,      1 Mio     261 079 040 octets   50 s
# Le NIVEAU ne change rien (16 Kio entre 19 et 22) ; le BLOC reprend 18 Mo, et
# sans coûter de temps : il y a moins de blocs a compresser. xz reprendrait
# encore 14 Mo mais decompresse plusieurs fois plus lentement, a chaque
# demarrage de chaque poste — c'est la raison du choix de zstd, inchangee.
SQUASHFS_BLOCK="${KILLBIT_SQUASHFS_BLOCK:-1M}"

# Prérequis déduits du binaire, pas devinés :
#   readelf -d : libcurl.so.4, libsodium.so.23, libstdc++.so.6, libgcc_s.so.1
#   strings    : hdparm, nvme, smartctl, blkdiscard, lsblk, udevadm
#   libcurl vers des endpoints HTTPS : réseau + autorités de certification
PACKAGES=(
  # bibliothèques dynamiques exigées par killbit
  libcurl4t64 libsodium23 libstdc++6 libgcc-s1
  # outils appelés par killbit
  hdparm nvme-cli smartmontools util-linux udev
  # identification matérielle
  dmidecode pciutils usbutils lshw
  # réseau
  ca-certificates curl iproute2 systemd-resolved
  # systemd-timesyncd : l'heure juste dès que le réseau répond. Ajouté après
  # l'échec du 2026-12-12 à l'atelier — killbit rendait « SSL certificate or
  # SSH remote key was not ok », c'est-à-dire libcurl 60, sur un poste dont
  # l'horloge précédait l'émission du certificat du serveur (19/11 08:17 UTC).
  # L'image n'avait aucune source d'heure : hwclock.service est masqué dans
  # Debian, systemd ne porte pas de /usr/lib/clock-epoch ici, et l'heure était
  # donc celle du firmware — ce qui n'est pas fiable sur un poste dont la pile
  # CMOS est morte. Les certificats du serveur durent 90 jours : sans heure
  # juste, aucune remontée n'est possible et killbit sort en code 1 sans rien
  # effacer. Coût mesuré dans ce chroot : 1 paquet, 93 ko de .deb, 203 ko
  # installés, aucune dépendance nouvelle.
  #
  # Le filet hors ligne qui l'accompagne est killbit-horloge.service : il pose
  # un plancher sur l'horloge, la date de construction de l'image, avant que le
  # front ne s'affiche — pour le cas où le NTP ne passe pas.
  systemd-timesyncd
  # diagnostic réseau à la main. Quand le front affiche « Impossible de
  # contacter le serveur », deux questions se posent dans cet ordre : le réseau
  # répond-il, et le nom se résout-il ? Sans ces deux commandes il n'y avait rien
  # pour les poser depuis le poste — busybox embarque bien les applets ping et
  # nslookup, mais le paquet Debian ne pose aucun lien vers elles, donc aucune
  # des deux n'est dans le PATH. Les vrais binaires valent mieux à l'atelier :
  # les messages sont ceux de la documentation, et bind9-dnsutils ajoute dig et
  # host au passage. Coût mesuré dans ce chroot : 13 paquets, 8,3 Mo installés,
  # 2,8 Mo de .deb, libxml2 et bind9-libs en représentant les deux tiers, et
  # 3 Mio d'ISO.
  #
  # À noter : Debian ne pose aucune capacité sur /usr/bin/ping (ni setuid ni
  # cap_net_raw), il s'appuie sur net.ipv4.ping_group_range. Sans conséquence
  # ici, où les consoles sont connectées en root — vérifié, « ping -c1 » répond.
  iputils-ping bind9-dnsutils
  # diagnostic sans fil. Demandés après le Latitude 5590 de l'atelier, remonté
  # « wifi non opérationnel » alors qu'une clé Ubuntu live y fait marcher le
  # Wi-Fi. À dire franchement : ces deux commandes ne RÉPARENT rien. killbit
  # conclut « non opérationnel » quand « nmcli dev wifi list » ne rend rien, et
  # cette sortie n'est vide que s'il n'existe aucune interface sans fil (mesuré
  # en VM : dès qu'une carte est là, nmcli imprime son en-tête, radio éteinte,
  # carte non gérée ou bloquée par rfkill). Débloquer une radio ne ferait donc
  # pas basculer le verdict — il n'y a pas de carte du tout à ce stade. Ce qui
  # manquait, c'était de pouvoir le CONSTATER sur place : rfkill dit si une
  # radio est bloquée en logiciel ou par l'interrupteur matériel, iw si le
  # noyau a enregistré un périphérique phy sans interface réseau. Les deux
  # alimentent la section Wi-Fi du rapport de configuration.
  # Coût mesuré dans ce chroot : 2 paquets, aucune dépendance nouvelle,
  # 150 ko de .deb, 431 Kio installés.
  rfkill iw
  # système live
  # systemd-sysv est INDISPENSABLE : il fournit /sbin/init. Avec --variant=minbase
  # et --no-install-recommends il n'est pas tiré, et le noyau panique au
  # démarrage sur « Attempted to kill init ». Vérifié en VM.
  linux-image-amd64 systemd-sysv live-boot live-config live-config-systemd
  # micrologiciels : réseau filaire et divers. Pas de blobs GPU, qui pèsent des
  # centaines de Mo pour un outil sans interface 3D. Le Wi-Fi est plus bas,
  # conditionné à KILLBIT_WITH_WIFI.
  firmware-linux-free firmware-misc-nonfree firmware-realtek
  # Dependances declarees par killbit lui-meme. Elles ne sont pas optionnelles :
  # le binaire porte une liste REQUIRED_PACKAGES, la controle au demarrage avec
  # « dpkg-query -W -f='${Status}' » — donc au niveau paquet, pas binaire — et
  # propose sinon de l'installer avec « sudo apt install ». Sur une image live
  # sans depot a jour, cette installation est au mieux lente, au pire
  # impossible : il faut les embarquer.
  #
  # Chacune est reellement appelee a l'execution, verifie dans les chaines du
  # binaire : inxi -G -s -N -A -C -M -m -I --output json (inventaire materiel,
  # d'ou libcpanel-json-xs-perl pour la sortie JSON), sensors -u, upower -i,
  # memtester, nmcli dev wifi list.
  sudo inxi libcpanel-json-xs-perl memtester lm-sensors upower network-manager
  # Les quatre dependances de COMPILATION de cette meme liste (build-essential,
  # g++, libsodium-dev, libcurl4-openssl-dev) ne sont pas ici : voir
  # KILLBIT_STUB_BUILD_DEPS plus bas.
  #
  # front de l'operateur. dialog plutot que whiptail parce qu'il s'appuie sur
  # libncursesw6, deja tiree par nano, la ou whiptail ajouterait libnewt et
  # libslang pour le meme service.
  dialog
  # zstd : sans ce binaire dans le chroot, initramfs-tools avertit « No zstd in
  # /usr/bin:/sbin:/bin, using gzip » et retombe sur gzip, alors que zstd est le
  # réglage par défaut de Debian 13. L'initramfs est alors plus gros et plus lent
  # à décompresser à chaque démarrage, pour 1 Mo économisé à la construction.
  zstd
  # confort opérateur en console. console-setup applique la disposition clavier :
  # sans elle, saisir « https:// » et un identifiant au clavier AZERTY est une
  # épreuve.
  less nano kbd console-setup
  # amorçage. Servent uniquement à FABRIQUER l'image, puis sont purgés du chroot
  # avant le squashfs (étape 6) : ils n'ont rien à faire dans l'image livrée.
  isolinux syslinux-common grub-efi-amd64-bin grub-common mtools dosfstools
)
BUILD_ONLY_PACKAGES=(isolinux syslinux-common grub-efi-amd64-bin grub-common mtools dosfstools)

# Wi-Fi. killbit teste le Wi-Fi de chaque portable — « nmcli dev wifi list »
# dans run_laptop_and_wifi_check, après avoir vu une batterie avec « upower -e »
# — et remonte le résultat au serveur sous "Type":"Wifi". Sans micrologiciel ni
# wpasupplicant, la carte ne s'initialise pas, nmcli ne renvoie rien, et le
# rapport porte « wifi non opérationnel » sur un poste dont la carte marche
# peut-être très bien. Ce n'était donc pas une limitation de confort mais une
# mesure fausse, enregistrée à chaque passage.
#
# Le coût sur l'ISO n'est pas la taille installée : squashfs recompresse ces
# blobs à peu près comme le fait le .deb. Mesuré dans le chroot (deb/installé) :
#   firmware-iwlwifi     15,9 / 111,4 Mo  Intel, majoritaire sur le parc pro
#   firmware-atheros     28,1 /  95,0 Mo  ath10k et ath11k (ath9k est dans le noyau)
#   firmware-brcm80211    5,1 /  17,9 Mo  Broadcom, Mac et grand public
#   firmware-libertas     3,5 /  11,1 Mo  Marvell
#   wpasupplicant + deps  1,7 /   4,6 Mo  sans lui NetworkManager ne pilote rien
#   wireless-regdb       0,01 /  0,04 Mo  base réglementaire ; sans elle le
#                                         balayage est restreint ou refusé
# firmware-ti-connectivity est écarté : wl12xx équipe des cartes embarquées,
# pas les portables d'un parc de réemploi.
if [[ "$KILLBIT_WITH_WIFI" == "1" ]]; then
  PACKAGES+=(
    wpasupplicant wireless-regdb
    firmware-iwlwifi firmware-atheros firmware-brcm80211 firmware-libertas
  )
fi

# Dependances de COMPILATION exigees par killbit. Le binaire porte une liste
# REQUIRED_PACKAGES de seize entrees et la controle au demarrage avec
# « dpkg-query -W -f='${Status}' <paquet> », en comparant a « install ok
# installed ». Quatre de ces entrees sont build-essential, g++, libsodium-dev
# et libcurl4-openssl-dev. Sous --yes, une seule manquante le fait tenter un
# « apt install » automatique et, s'il echoue, SORTIR EN CODE 1 sans effacer
# un seul disque. Elles ne sont donc pas optionnelles.
#
# Mais killbit ne compile rien : c'est un binaire deja lie. Verifie dans ses
# chaines plutot que suppose — « g++ » n'y figure qu'une fois, dans la liste
# elle-meme, et « gcc » nulle part ailleurs que dans .gcc_except_table ; aucun
# appel a un compilateur, a make ou a un en-tete. Sa bibliotheque sodium est
# deja la, en version d'execution (libsodium23).
#
# Les installer pour de vrai coute 89 paquets, 439 Mo installes et 88 Mo
# d'ISO, pour une chaine de compilation que rien n'appelle jamais. On satisfait
# donc son critere exactement : quatre paquets dpkg VIDES, qui portent ces noms
# et rendent « install ok installed ». Mettre KILLBIT_STUB_BUILD_DEPS=0
# reembarque la vraie chaine, le jour ou killbit compilerait quelque chose.
KILLBIT_STUB_BUILD_DEPS="${KILLBIT_STUB_BUILD_DEPS:-1}"
BUILD_DEPS_KILLBIT=(build-essential g++ libsodium-dev libcurl4-openssl-dev)
if [[ "$KILLBIT_STUB_BUILD_DEPS" != "1" ]]; then
  PACKAGES+=("${BUILD_DEPS_KILLBIT[@]}")
fi

# Mode navigateur : X minimal et firefox, sans gestionnaire de fenêtres.
if [[ "$KILLBIT_WITH_BROWSER" == "1" ]]; then
  PACKAGES+=(
    xserver-xorg-core xserver-xorg-input-libinput xserver-xorg-video-all
    xinit xauth fonts-dejavu-core xterm firefox-esr
  )
fi

log() { printf '\n[%s] %s\n' "$(date '+%H:%M:%S')" "$*"; }
die() { printf 'ERREUR : %b\n' "$*" >&2; exit 1; }

[[ ${EUID} -eq 0 ]] || die "Ce script doit être exécuté avec sudo."
[[ -d "$OVERLAY_SRC" ]] || die "Introuvable : $OVERLAY_SRC"

for cmd in debootstrap mksquashfs xorriso curl; do
  command -v "$cmd" >/dev/null || die "Commande requise absente : $cmd"
done

# debootstrap vérifie la signature de l'archive. Sur un hôte Ubuntu, seul le
# trousseau Ubuntu est présent et l'amorçage d'une base Debian échoue sur une
# erreur GPG peu explicite. On échoue tôt, avec la commande qui corrige.
DEBIAN_KEYRING="/usr/share/keyrings/debian-archive-keyring.gpg"
DEBOOTSTRAP_OPTS=(--arch=amd64 --variant=minbase)
if [[ -f "$DEBIAN_KEYRING" ]]; then
  DEBOOTSTRAP_OPTS+=(--keyring "$DEBIAN_KEYRING")
elif ! [[ -f /etc/debian_version ]] || ! grep -qi debian /etc/os-release; then
  die "Trousseau Debian absent : $DEBIAN_KEYRING\n  Corriger avec : sudo apt-get install -y debian-archive-keyring"
fi

mounted=()
cleanup() {
  local m
  for ((i=${#mounted[@]}-1; i>=0; i--)); do
    m="${mounted[i]}"
    if mountpoint -q "$m"; then
      umount "$m" 2>/dev/null || true
    fi
  done
}
trap cleanup EXIT

bind_mount() {
  local target="$1"
  shift
  mount "$@" "$target"
  # Détacher la propagation du montage. Sans cela, / étant monté en « shared »
  # sur une Ubuntu de bureau, un démontage côté chroot se propage à l'hôte :
  # une construction interrompue a ainsi cassé le /dev/pts d'une machine, qui a
  # dû être redémarrée. En rslave, le chroot reçoit les changements de l'hôte
  # mais ne lui en renvoie aucun.
  mount --make-rslave "$target" 2>/dev/null \
    || mount --make-slave "$target" 2>/dev/null \
    || echo "AVERTISSEMENT : propagation non détachée pour $target" >&2
  mounted+=("$target")
}

# --- 1. killbit d'abord : inutile de construire si le binaire est inattendu ---
log "Téléchargement de killbit depuis $KILLBIT_URL"
install -d -m 0755 "$WORK_ROOT"
curl -fsSL --retry 3 --retry-delay 2 -o "$WORK_ROOT/killbit" "$KILLBIT_URL" \
  || die "Téléchargement de killbit impossible"
actual_sha="$(sha256sum "$WORK_ROOT/killbit" | cut -d' ' -f1)"
if [[ -n "$KILLBIT_SHA256" ]]; then
  [[ "$actual_sha" == "$KILLBIT_SHA256" ]] \
    || die "Empreinte killbit inattendue.\n  attendue : $KILLBIT_SHA256\n  obtenue  : $actual_sha"
  log "Empreinte killbit vérifiée : $actual_sha"
else
  log "Empreinte killbit (aucune attendue fournie) : $actual_sha"
fi
file "$WORK_ROOT/killbit" | grep -q 'ELF 64-bit' || die "killbit n'est pas un ELF 64 bits"

# --- 2. Chroot de base --------------------------------------------------------
if [[ -d "$CHROOT" ]]; then
  log "Chroot existant réutilisé : $CHROOT (supprimer $WORK_ROOT pour repartir de zéro)"
else
  [[ "$KILLBIT_RAPIDE" == "1" ]] \
    && die "Construction rapide impossible : aucun chroot dans $CHROOT.\n  Lancer une construction complète d'abord (sans KILLBIT_RAPIDE=1)."
  log "Debootstrap de $DISTRO (plusieurs minutes)"
  debootstrap "${DEBOOTSTRAP_OPTS[@]}" "$DISTRO" "$CHROOT" "$MIRROR"
fi

bind_mount "$CHROOT/dev" --bind /dev
bind_mount "$CHROOT/dev/pts" --bind /dev/pts
bind_mount "$CHROOT/proc" -t proc proc
bind_mount "$CHROOT/sys" -t sysfs sysfs
install -m 0644 /etc/resolv.conf "$CHROOT/etc/resolv.conf"

# non-free-firmware est une composante distincte depuis Debian 12 : sans elle,
# les micrologiciels réseau sont introuvables et beaucoup de portables anciens
# démarrent sans carte Wi-Fi ni Ethernet fonctionnelle.
cat > "$CHROOT/etc/apt/sources.list" <<EOF
deb $MIRROR $DISTRO main non-free-firmware
deb $MIRROR $DISTRO-updates main non-free-firmware
deb http://security.debian.org/debian-security $DISTRO-security main non-free-firmware
EOF

cat > "$CHROOT/usr/sbin/policy-rc.d" <<'EOF'
#!/bin/sh
exit 101
EOF
chmod +x "$CHROOT/usr/sbin/policy-rc.d"

# Documentation, pages de manuel et traductions : une cinquantaine de Mo dans
# une base minbase, davantage une fois la centaine de paquets installée, pour
# une image que personne ne lit hors ligne. Les règles ne s'appliquent qu'aux
# installations suivantes : ce que debootstrap a déjà posé est retiré à l'étape 6.
install -d -m 0755 "$CHROOT/etc/dpkg/dpkg.cfg.d"
cat > "$CHROOT/etc/dpkg/dpkg.cfg.d/01-killbit-minimal" <<'EOF'
path-exclude=/usr/share/doc/*
path-exclude=/usr/share/man/*
path-exclude=/usr/share/info/*
path-exclude=/usr/share/groff/*
path-exclude=/usr/share/locale/*
# Le français est conservé : c'est la langue des opérateurs.
path-include=/usr/share/locale/fr/*
path-include=/usr/share/locale/fr_FR*/*
EOF

in_chroot() { chroot "$CHROOT" /usr/bin/env -i HOME=/root PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin DEBIAN_FRONTEND=noninteractive "$@"; }

# --- 3. Paquets ---------------------------------------------------------------
if [[ "$KILLBIT_RAPIDE" == "1" ]]; then
  log "Construction rapide : apt saute, le chroot est repris tel quel"
else
  log "apt-get update"
  in_chroot apt-get update
  in_chroot apt-get upgrade -y
  # L'initramfs etait regenere QUATRE fois par construction, mesure sur la CI :
  # deux fois pendant l'installation des paquets (linux-image, puis live-boot),
  # une fois explicitement, une derniere fois par les declencheurs dpkg de la
  # purge des paquets de fabrication. Seule la DERNIERE compte — les trois
  # autres sont du travail jete, 8 a 15 s chacune selon la machine.
  #
  # On gele donc la regeneration automatique pendant toute la phase apt, et on
  # en fait une a la fin, quand le contenu du chroot est definitif.
  #
  # Il en reste DEUX sur une construction a froid, pas une : le reglage
  # « update_initramfs=no » exempte explicitement l'installation d'un noyau, et
  # le postinst de linux-image en genere donc une au passage. Sur un chroot
  # reutilise, ou le noyau est deja la, il n'en reste bien qu'une.
  #
  # initramfs-tools est installe seul d'abord, et c'est volontaire : sans noyau,
  # son installation ne declenche aucune generation, et le fichier de
  # configuration lui appartient alors. L'ecrire avant en aurait fait un
  # conffile en conflit, que dpkg aurait signale a chaque construction.
  log "initramfs-tools, et gel de la regeneration automatique"
  in_chroot apt-get install -y --no-install-recommends initramfs-tools
  sed -i 's/^update_initramfs=.*/update_initramfs=no/' \
    "$CHROOT/etc/initramfs-tools/update-initramfs.conf"

  log "Installation des paquets (${#PACKAGES[@]} paquets, sans recommandations)"
  # --no-install-recommends garde l'image légère ; c'est pour cela que les pilotes
  # d'entrée X (xserver-xorg-input-libinput) sont listés explicitement, sans quoi
  # le clavier et la souris ne fonctionneraient pas sous X.
  in_chroot apt-get install -y --no-install-recommends "${PACKAGES[@]}"

  # Paquets vides pour les dependances de compilation de killbit (voir le bloc
  # KILLBIT_STUB_BUILD_DEPS). dpkg-deb construit un .deb sans aucun fichier : la
  # base dpkg le declare installe, « dpkg-query -W -f='${Status}' » rend
  # « install ok installed », et rien n'est ajoute a l'image. La description dit
  # ce qu'ils sont : personne ne doit decouvrir en atelier qu'un g++ de l'image
  # ne compile pas.
  if [[ "$KILLBIT_STUB_BUILD_DEPS" == "1" ]]; then
    log "Paquets vides pour les dependances de compilation (${#BUILD_DEPS_KILLBIT[@]})"
    # shellcheck disable=SC2016  # quotes simples voulues : ce script s'evalue
    # dans le chroot. $p vient de son propre « for », et le -f='${Status}' doit
    # arriver a dpkg-query tel quel, comme killbit l'ecrit.
    in_chroot /bin/bash -c '
      set -Eeuo pipefail
      rm -rf /tmp/stub && mkdir -p /tmp/stub
      for p in "$@"; do
        mkdir -p "/tmp/stub/$p/DEBIAN"
        cat > "/tmp/stub/$p/DEBIAN/control" <<CTRL
Package: $p
Version: 0+killbit-image1
Architecture: all
Maintainer: Action Numerique Solidaire <contact@actionnumeriquesolidaire.org>
Section: metapackages
Priority: optional
Description: paquet VIDE, present pour le controle de dependances de killbit
 killbit verifie la presence de $p avec dpkg-query avant d_effacer, et
 s_arrete sans rien effacer si le paquet manque. Il ne s_en sert jamais : le
 binaire est deja compile. Ce paquet ne contient donc AUCUN fichier, et
 n_apporte pas la fonction du vrai $p. Pour construire une image avec la
 vraie chaine de compilation : KILLBIT_STUB_BUILD_DEPS=0 ./build-iso.sh
CTRL
        dpkg-deb --build --root-owner-group "/tmp/stub/$p" "/tmp/stub/$p.deb" >/dev/null
      done
      dpkg -i /tmp/stub/*.deb
      for p in "$@"; do
        st=$(dpkg-query -W -f='"'"'${Status}'"'"' "$p")
        [ "$st" = "install ok installed" ] \
          || { echo "ERREUR : $p rend « $st » et non « install ok installed »" >&2; exit 1; }
      done
      rm -rf /tmp/stub
    ' _ "${BUILD_DEPS_KILLBIT[@]}"
  fi

  # Un chroot réutilisé d'une construction à l'autre garde l'ANCIEN noyau quand
  # linux-image-amd64 passe à une nouvelle version : les deux restent installés,
  # avec leurs modules (108 Mo chacun), leurs initramfs (42 Mo) et leurs vmlinuz,
  # et le squashfs embarque les deux. Mesuré : 414 Mo d'ISO au lieu de 323, pour
  # un noyau dont rien ne démarre jamais. Une construction neuve n'a qu'un noyau
  # et ne voit donc pas le problème — c'est la raison pour laquelle la CI ne
  # l'aurait pas attrapé. On ne garde que celui que tire linux-image-amd64.
  log "Purge des noyaux surnuméraires"
  # shellcheck disable=SC2016  # quotes simples voulues : ce script s'evalue dans
  # le chroot, et les « ${...} » sont des formats pour dpkg-query, pas des
  # variables de l'hote.
  in_chroot /bin/bash -c '
    garde="$(dpkg-query -W -f="\${Depends}" linux-image-amd64 2>/dev/null \
      | tr "," "\n" | grep -o "linux-image-[0-9][^ ]*" | head -1)"
    [ -n "$garde" ] || { echo "  noyau a garder indetermine, rien a purger"; exit 0; }
    echo "  noyau garde : $garde"
    for p in $(dpkg-query -W -f="\${Package}\n" "linux-image-[0-9]*" 2>/dev/null); do
      case "$p" in "$garde"*) continue ;; esac
      echo "  purge : $p"
      apt-get purge -y "$p" || exit 1
    done
  '

fi

# --- 4. killbit et overlay ----------------------------------------------------
log "Installation de killbit et de l'overlay"
install -D -m 0755 -o root -g root "$WORK_ROOT/killbit" "$CHROOT/usr/local/bin/killbit"
printf 'url=%s\nsha256=%s\nbase=debian-%s\nreport_url=%s\nfront=%s\nwifi=%s\nmode=%s\ndeps_compilation=%s\nconstruction=%s\nbuilt=%s\n' \
  "$KILLBIT_URL" "$actual_sha" "$DISTRO" "$KILLBIT_REPORT_URL" "guide" \
  "$([[ "$KILLBIT_WITH_WIFI" == "1" ]] && echo oui || echo non)" \
  "$([[ "$KILLBIT_WITH_BROWSER" == "1" ]] && echo graphique || echo console)" \
  "$([[ "$KILLBIT_STUB_BUILD_DEPS" == "1" ]] && echo vides || echo reelles)" \
  "$([[ "$KILLBIT_RAPIDE" == "1" ]] && echo rapide || echo complete)" \
  "$(date -u '+%Y-%m-%dT%H:%M:%SZ')" \
  > "$CHROOT/etc/killbit-image-release"

cp -a "$OVERLAY_SRC/." "$CHROOT/"
# cp -a conserve l'UID du dépôt (1000) : sans ce chown, des fichiers exécutés en
# root au démarrage appartiendraient à un utilisateur non privilégié dans l'image.
while IFS= read -r -d '' rel; do
  chown root:root "$CHROOT/$rel"
done < <(cd "$OVERLAY_SRC" && find . -mindepth 1 -printf '%P\0')
chmod 0755 "$CHROOT/usr/local/sbin/killbit-session.sh"
# killbit-session.sh n'est plus un front concurrent mais le filet du front
# guide : .bash_profile y retombe si dialog manque ou s'il n'y a pas de
# terminal de controle, et l'operateur y arrive par Echap sur l'ecran de
# saisie.
chmod 0755 "$CHROOT/usr/local/sbin/killbit-guide.sh"
chmod 0755 "$CHROOT/usr/local/sbin/killbit-dns-netboot.sh"
# Rapport de configuration : memoire (barrettes et emplacements), disques
# (nombre et nature), licence Windows du firmware (table ACPI MSDM), etat du
# Wi-Fi. Appele par le front avant chaque effacement, et par la commande
# « inventaire » en console.
chmod 0755 "$CHROOT/usr/local/sbin/killbit-inventaire.sh"
# Remontee d'etat au serveur BITS. Sans « bits_serveur= » sur la ligne du
# noyau — donc partout sauf sur un poste demarre par le reseau depuis BITS —
# ce script sort aussitot sans rien envoyer.
chmod 0755 "$CHROOT/usr/local/sbin/killbit-bits.sh"

# Historique pré-rempli : la commande d'effacement est alors accessible d'une
# seule flèche vers le haut, ce qui évite de la retaper — URL comprise — sur
# chaque poste. La dernière ligne est celle que renvoie la première flèche.
# Le marqueur <id_du_poste> est laissé tel quel volontairement : s'il n'est pas
# remplacé, le shell refuse la ligne (c'est une redirection invalide) et rien
# ne s'exécute.
#
# Le shell n'est qu'un detour dans cette image : la DERNIERE ligne, celle que
# ramene la premiere fleche vers le haut, est donc « guide », le retour au
# front, et non une commande d'effacement a completer.
# « inventaire » est place AVANT la commande d'effacement : la premiere fleche
# ramene « guide », la DEUXIEME la commande d'effacement — c'est ce que dit la
# documentation, et ce que l'atelier a dans les doigts. Une entree de plus
# entre les deux aurait decale ce geste-la.
cat > "$CHROOT/root/.bash_history" <<EOF
killbit --help
killbit --check
inventaire
killbit -i <id_du_poste> -u $KILLBIT_REPORT_URL
guide
EOF
chmod 0600 "$CHROOT/root/.bash_history"

# Hors mode navigateur, il n'y a pas de serveur X : laisser un .xinitrc
# rendrait le chemin de démarrage ambigu dans .bash_profile.
if [[ "$KILLBIT_WITH_BROWSER" != "1" ]]; then
  rm -f "$CHROOT/root/.xinitrc"
fi

# Connexion automatique en root sur tty1, qui enchaîne sur le front.
#
# tty2 et tty3 en plus : ce sont les consoles de secours, atteintes par
# Ctrl+Alt+F2 et Ctrl+Alt+F3. Elles sont demarrees des l'amorcage et deja
# connectees en root — sans ce reglage, la bascule tombe sur une invite de
# connexion que personne ne peut franchir, le compte root de l'image n'ayant
# pas de mot de passe. C'est la sortie qui marche a TOUT moment, y compris
# pendant que killbit ecrit sur les disques, la ou les sorties du front
# (Echap, « Shell ») supposent que dialog a la main.
for console in tty1 tty2 tty3; do
  install -d -m 0755 "$CHROOT/etc/systemd/system/getty@$console.service.d"
  cat > "$CHROOT/etc/systemd/system/getty@$console.service.d/override.conf" <<'EOF'
[Service]
ExecStart=
ExecStart=-/sbin/agetty --autologin root --noclear %I $TERM
EOF
done
# getty@tty1 est demarre d'office ; les deux autres sont activees pour etre
# la des l'amorcage. logind les lancerait de toute facon a la bascule, par son
# alias autovt@ttyN qui resout vers getty@ttyN et prend donc le meme reglage,
# mais une console deja ouverte est une console dont on ne depend pas pour
# demarrer au bon moment.
in_chroot systemctl enable getty@tty2.service getty@tty3.service

cat > "$CHROOT/etc/default/keyboard" <<EOF
XKBMODEL="pc105"
XKBLAYOUT="$KILLBIT_KEYMAP"
XKBVARIANT=""
XKBOPTIONS=""
BACKSPACE="guess"
EOF

# killbit appelle « nmcli dev wifi list » : NetworkManager doit tourner, et deux
# gestionnaires réseau concurrents sur les mêmes interfaces se gênent. On retient
# donc NetworkManager seul pour les interfaces, et systemd-resolved pour le DNS
# — c'est la combinaison que NetworkManager détecte et utilise d'office, et
# /etc/resolv.conf pointe sur son stub.
# Sans cela l'image démarre sans adresse IP et killbit ne remonte aucun rapport.
in_chroot systemctl enable NetworkManager.service systemd-resolved.service killbit-ready.service
# En amorçage par le réseau, NetworkManager ne gère pas la carte qui porte la
# racine NFS (live-boot la déclare « manual » pour ne pas la couper) : il ne
# transmet donc jamais à resolved le DNS reçu en DHCP, et plus un nom ne se
# résout. Ce service le fait, depuis /run/net-<carte>.conf. Mesuré en labo :
# sans lui, un poste démarré en PXE/NFS échoue sur « Impossible de contacter
# le serveur » sans rien effacer.
in_chroot systemctl enable killbit-dns-netboot.service
# L'heure, avant tout le reste : sans elle la vérification du certificat du
# serveur échoue et le passage sort en code 1 sans rien effacer. Le plancher est
# hors ligne et immédiat, timesyncd donne l'heure juste dès que le réseau
# répond. Les deux, parce qu'aucun des deux ne suffit : le plancher ne sait rien
# d'une image vieille de plus de 90 jours, et le NTP ne passe pas partout.
in_chroot systemctl enable killbit-horloge.service
# timesyncd toléré en échec, et lui seul : il vient d'un paquet, donc il manque
# dans un chroot repris par KILLBIT_RAPIDE=1 — où apt ne passe pas. Une image
# publiée qui en serait privée est refusée par la CI, qui contrôle le paquet et
# son lien d'activation.
in_chroot systemctl enable systemd-timesyncd.service \
  || log "systemd-timesyncd absent de ce chroot : image sans heure juste (construction rapide ?)"

in_chroot systemctl disable systemd-networkd.service 2>/dev/null || true

echo "killbit-live" > "$CHROOT/etc/hostname"

# --- 5. Chargeur UEFI (GRUB), construit DANS le chroot ------------------------
# Ces artefacts ne dependent que des paquets Debian, jamais de ce depot : en
# construction rapide on reprend ceux de la construction precedente, qui sont
# dans $WORK_ROOT a cote du chroot. Ils manquent ? C'est que le chroot n'a
# jamais servi a une construction complete, et la rapide n'a rien a reprendre.
if [[ "$KILLBIT_RAPIDE" == "1" ]]; then
  [[ -f "$WORK_ROOT/efi.img" && -f "$WORK_ROOT/bios/isolinux.bin" ]] \
    || die "Construction rapide impossible : les artefacts d_amorcage manquent dans $WORK_ROOT.\n  Lancer une construction complete d_abord (sans KILLBIT_RAPIDE=1)."
  log "Construction rapide : chargeurs repris de $WORK_ROOT"
else
  log "Construction du chargeur UEFI (GRUB x86_64-efi)"
  # NE PAS redefinir prefix ici. grub-mkstandalone embarque ses modules dans un
  # memdisk et prefix pointe dessus ; le faire pointer vers l'ISO fait chercher
  # les modules dans /boot/grub/x86_64-efi/ qui n'existe pas sur le media, et
  # GRUB tombe sur son invite avec « configfile.mod not found ». Verifie en VM.
  # search suffit : il positionne $root sur l'ISO pour la lecture du menu.
  cat > "$CHROOT/tmp/grub-embed.cfg" <<EOF
search --no-floppy --set=root --label $VOLID
configfile /boot/grub/grub.cfg
EOF

  # shellcheck disable=SC2016  # quotes simples voulues : ce script s'evalue
  # dans le chroot, pas sur l'hote. Une expansion ici casserait grub-mkstandalone.
  in_chroot /bin/bash -c '
    set -Eeuo pipefail
    grub-mkstandalone -O x86_64-efi -o /tmp/BOOTX64.EFI \
      --locales= --themes= --fonts= \
      "boot/grub/grub.cfg=/tmp/grub-embed.cfg"
    kb=$(( ($(stat -c %s /tmp/BOOTX64.EFI) / 1024) + 512 ))
    mkfs.vfat -n KILLBITEFI -C /tmp/efi.img "$kb" >/dev/null
    mmd   -i /tmp/efi.img ::/EFI ::/EFI/BOOT
    mcopy -i /tmp/efi.img /tmp/BOOTX64.EFI ::/EFI/BOOT/BOOTX64.EFI
  '
  install -m 0644 "$CHROOT/tmp/efi.img" "$WORK_ROOT/efi.img"
  rm -f "$CHROOT/tmp/efi.img" "$CHROOT/tmp/BOOTX64.EFI" "$CHROOT/tmp/grub-embed.cfg"

  # Les artefacts d'amorçage BIOS sont sortis du chroot MAINTENANT, pour que les
  # paquets qui les fournissent puissent être purgés avant le squashfs. Les lus
  # plus tard depuis le chroot, ils y auraient obligé à garder 37 Mo d'outils de
  # fabrication dans l'image livrée.
  log "Extraction des artefacts isolinux"
  install -d -m 0755 "$WORK_ROOT/bios"
  install -m 0644 "$CHROOT/usr/lib/ISOLINUX/isolinux.bin" "$WORK_ROOT/bios/isolinux.bin"
  install -m 0644 "$CHROOT/usr/lib/ISOLINUX/isohdpfx.bin" "$WORK_ROOT/bios/isohdpfx.bin"
  cp -a "$CHROOT/usr/lib/syslinux/modules/bios/"*.c32 "$WORK_ROOT/bios/" 2>/dev/null || true

fi

# --- 6. Nettoyage -------------------------------------------------------------
if [[ "$KILLBIT_RAPIDE" == "1" ]]; then
  log "Construction rapide : purge et menage sautes (deja faits dans ce chroot)"
else
  # Les outils de fabrication de l'amorçage ne servent plus : leurs artefacts sont
  # déjà sortis du chroot. 37 Mo installés qui n'ont rien à faire dans une image
  # dont le seul rôle est d'effacer des disques.
  log "Purge des paquets de fabrication (${#BUILD_ONLY_PACKAGES[@]} paquets)"
  in_chroot apt-get purge -y "${BUILD_ONLY_PACKAGES[@]}"
  in_chroot apt-get autoremove --purge -y

  # Ce que debootstrap a posé avant les règles dpkg d'exclusion.
  log "Retrait de la documentation et des traductions déjà installées"
  for d in usr/share/doc usr/share/man usr/share/info usr/share/groff; do
    if [[ -d "${CHROOT:?}/$d" ]]; then
      find "${CHROOT:?}/$d" -mindepth 1 -delete 2>/dev/null || true
    fi
  done
  if [[ -d "${CHROOT:?}/usr/share/locale" ]]; then
    find "${CHROOT:?}/usr/share/locale" -mindepth 1 -maxdepth 1 -type d \
      ! -name 'fr' ! -name 'fr_FR*' -exec rm -rf {} + 2>/dev/null || true
  fi

fi

in_chroot apt-get clean
rm -f "$CHROOT/usr/sbin/policy-rc.d"
rm -rf "$CHROOT/var/lib/apt/lists/"*
# Supprimer resolv.conf sans rien mettre à la place laisse le live sans aucune
# résolution DNS, donc sans remontée de rapport possible.
ln -sfn ../run/systemd/resolve/stub-resolv.conf "$CHROOT/etc/resolv.conf"

cleanup
trap - EXIT

# --- 7. Noyau, initrd, squashfs -----------------------------------------------
# L'unique generation de l'initramfs, et la derniere operation qui touche au
# chroot : live-boot est installe (ses hooks y seront donc), les paquets de
# fabrication sont purges, la documentation est retiree. On remet d'abord le
# reglage par defaut — livrer une image ou update-initramfs serait
# silencieusement desactive serait un piege pour qui installerait un noyau
# depuis elle — puis on repart d'un initramfs NEUF plutot que de mettre a jour
# celui qu'un chroot reutilise traine peut-etre.
if [[ "$KILLBIT_RAPIDE" == "1" ]] && compgen -G "$CHROOT/boot/initrd.img-*" >/dev/null; then
  # Rien n'a bouge dans le chroot : l'initramfs de la construction precedente
  # est exactement celui qu'on regenererait.
  log "Construction rapide : initramfs repris tel quel"
else
  log "Generation de l'initramfs (la derniere, avec le support live-boot)"
  sed -i 's/^update_initramfs=.*/update_initramfs=yes/' \
    "$CHROOT/etc/initramfs-tools/update-initramfs.conf"
  rm -f "$CHROOT"/boot/initrd.img-*
  in_chroot update-initramfs -c -k all
fi

log "Extraction du noyau et de l'initrd"
install -d -m 0755 "$ISO_STAGE/live" "$ISO_STAGE/isolinux" "$ISO_STAGE/boot/grub"
kernel="$(find "$CHROOT/boot" -maxdepth 1 -name 'vmlinuz-*' | sort -V | tail -n1)"
initrd="$(find "$CHROOT/boot" -maxdepth 1 -name 'initrd.img-*' | sort -V | tail -n1)"
[[ -n "$kernel" && -n "$initrd" ]] || die "Noyau ou initrd introuvable dans $CHROOT/boot"
install -m 0644 "$kernel" "$ISO_STAGE/live/vmlinuz"
install -m 0644 "$initrd" "$ISO_STAGE/live/initrd.img"

log "Construction de filesystem.squashfs"
rm -f "$ISO_STAGE/live/filesystem.squashfs"
mksquashfs "$CHROOT" "$ISO_STAGE/live/filesystem.squashfs" \
  -comp "$SQUASHFS_COMP" -Xcompression-level "$SQUASHFS_LEVEL" \
  -b "$SQUASHFS_BLOCK" \
  -noappend -wildcards -no-progress \
  -e "boot/vmlinuz-*" -e "boot/initrd.img-*"

# --- 8. Menus d'amorçage ------------------------------------------------------
log "Préparation des chargeurs"
install -m 0644 "$WORK_ROOT/bios/isolinux.bin" "$ISO_STAGE/isolinux/isolinux.bin"
cp -a "$WORK_ROOT/bios/"*.c32 "$ISO_STAGE/isolinux/" 2>/dev/null || true

cat > "$ISO_STAGE/isolinux/isolinux.cfg" <<EOF
DEFAULT killbit
PROMPT 0
TIMEOUT 50

LABEL killbit
  MENU LABEL killbit -- effacement securise
  KERNEL /live/vmlinuz
  APPEND initrd=/live/initrd.img boot=live components quiet console=tty0 console=ttyS0,115200n8
EOF

install -m 0644 "$WORK_ROOT/efi.img" "$ISO_STAGE/boot/grub/efi.img"
cat > "$ISO_STAGE/boot/grub/grub.cfg" <<EOF
set default=0
set timeout=5

menuentry "killbit -- effacement securise" {
    linux /live/vmlinuz boot=live components quiet console=tty0 console=ttyS0,115200n8
    initrd /live/initrd.img
}
EOF

# --- 9. Assemblage ------------------------------------------------------------
log "Construction de l'ISO"
install -d -m 0755 "$(dirname "$OUTPUT_ISO")"
rm -f "$OUTPUT_ISO"
# Deux entrées El Torito : BIOS (isolinux) puis UEFI (efi.img). -isohybrid-mbr et
# -isohybrid-gpt-basdat rendent l'ISO dd-able sur clé USB dans les deux modes.
xorriso -as mkisofs \
  -r -V "$VOLID" -J -l \
  -isohybrid-mbr "$WORK_ROOT/bios/isohdpfx.bin" \
  -b isolinux/isolinux.bin -c isolinux/boot.cat \
  -no-emul-boot -boot-load-size 4 -boot-info-table \
  -eltorito-alt-boot \
  -e boot/grub/efi.img -no-emul-boot \
  -isohybrid-gpt-basdat \
  -o "$OUTPUT_ISO" "$ISO_STAGE"

# Empreinte au nom nu : le fichier doit rester verifiable par
# « sha256sum -c killbit-live.iso.sha256 » a cote de l'ISO telechargee,
# donc sans le chemin de la machine de construction.
( cd "$(dirname "$OUTPUT_ISO")" && sha256sum "$(basename "$OUTPUT_ISO")" ) \
  | tee "${OUTPUT_ISO}.sha256"
log "Terminé : $OUTPUT_ISO ($(du -h "$OUTPUT_ISO" | cut -f1))"
echo "killbit embarqué : sha256 $actual_sha"
echo "Pour écrire sur une clé USB :"
echo "  sudo dd if=\"$OUTPUT_ISO\" of=/dev/sdX bs=4M status=progress conv=fsync"
