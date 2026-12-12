#!/usr/bin/env bash
# L'heure du poste, et pourquoi elle décide du sort du passage.
#
# killbit contacte son serveur en HTTPS AVANT d'écrire quoi que ce soit, et sort
# en code 1 s'il n'y arrive pas. Si l'horloge du poste est dans le passé, la
# vérification du certificat du serveur échoue — « certificate is not yet
# valid » —, libcurl rend 60, killbit rend 1, et aucun disque n'est effacé.
#
# Mesuré le 2026-12-12, depuis le chroot de cette image : le certificat du
# serveur a été émis le 19/11 à 08:17 UTC. À l'heure juste, la requête rend 200
# et « ssl_verify=0 » ; avec la seule horloge reculée, elle rend 60 à toute date
# antérieure. Ce sont des certificats Let's Encrypt de 90 jours, et les six
# hôtes que le binaire killbit porte en dur ont tous été renouvelés dans les six
# dernières semaines : un poste en retard de plus d'un mois échoue partout.
#
# Or l'image n'avait aucune source d'heure : ni systemd-timesyncd, ni chrony, ni
# ntp, hwclock.service masqué, pas de /usr/lib/clock-epoch pour que systemd
# avance l'horloge au démarrage. L'heure était celle du firmware, telle quelle —
# c'est-à-dire exactement ce qui n'est pas fiable sur un poste à reconditionner
# dont la pile CMOS est morte ou dont le BIOS a été remis à zéro.
#
# Deux filets, dans cet ordre :
#   - ce script au démarrage : l'horloge ne peut pas être plus ancienne que
#     l'image qui la lit. Hors ligne, immédiat, sans configuration ;
#   - systemd-timesyncd ensuite : dès que le réseau répond, l'heure devient
#     juste. C'est lui, et lui seul, qui règle le cas d'une image vieille de
#     plus de 90 jours, dont le plancher précéderait le certificat du jour.
#
# Sur un réseau PXE fermé, le pool Debian est hors d'atteinte, et timesyncd ne
# connaît que lui : NetworkManager ne porte pas l'option DHCP 42 jusqu'à
# timesyncd — seul systemd-networkd le fait, et le front a besoin du nmcli de
# NetworkManager —, et cette image n'a que 0..3.debian.pool.ntp.org compilés en
# dur. D'où le troisième filet, « --ntp » : il écrit l'hôte de « bits_serveur= »
# — celui du menu PXE, déjà lu par killbit-bits.sh — en tête de NTP=, le pool
# Debian derrière, dans la MÊME liste. Un « NTP= » seul désactive le repli
# FallbackNTP : un serveur BITS muet priverait alors le poste d'une heure qu'il
# avait. Sans « bits_serveur= » — clé USB, autre serveur — ce mode ne fait rien.
#
# Le plancher ne RECULE jamais l'horloge, et il n'écrit pas dans l'horloge
# matérielle du poste : il avance l'heure système, rien d'autre.
#
# Usage :
#   killbit-horloge.sh --plancher   avance l'heure si elle précède l'image
#   killbit-horloge.sh --ntp        prend le serveur de temps de BITS, s'il y en a
#   killbit-horloge.sh --resume     une ligne, pour le front et le rapport
#   killbit-horloge.sh --complet    le détail, pour le journal du passage
set -uo pipefail

# Le fichier d'identité de l'image, écrit par build-iso.sh : c'est son champ
# « built= » qui sert de plancher.
RELEASE="${KILLBIT_RELEASE:-/etc/killbit-image-release}"
# Les trois variables qui rendent ce script testable sans toucher à l'horloge
# de la machine : une heure imposée, une commande de réglage qui n'est pas
# « date -s », et un état NTP imposé.
MAINTENANT="${KILLBIT_HORLOGE_MAINTENANT:-}"
REGLER="${KILLBIT_HORLOGE_REGLER:-}"
NTP_FORCE="${KILLBIT_HORLOGE_NTP:-}"
# Et les trois qui rendent « --ntp » testable : la ligne du noyau, le dossier
# de surcharge de timesyncd, la commande qui le relance.
CMDLINE="${KILLBIT_HORLOGE_CMDLINE:-/proc/cmdline}"
DROPIN="${KILLBIT_HORLOGE_DROPIN:-/run/systemd/timesyncd.conf.d}"
RELANCE="${KILLBIT_HORLOGE_RELANCE:-systemctl try-restart --no-block systemd-timesyncd.service}"
# Les quatre serveurs que timesyncd porte compilés en dur dans cette image.
# On les réécrit explicitement derrière celui de BITS, parce qu'un « NTP= »
# renseigné annule FallbackNTP.
POOL="0.debian.pool.ntp.org 1.debian.pool.ntp.org 2.debian.pool.ntp.org 3.debian.pool.ntp.org"

maintenant() {
  if [[ -n "$MAINTENANT" ]]; then printf '%s' "$MAINTENANT"; else date -u +%s; fi
}

# Epoch de la date de construction de l'image. Rend 1 si elle est illisible :
# sans elle il n'y a pas de plancher, et on ne touche à rien.
construction() {
  local brut
  [[ -r "$RELEASE" ]] || return 1
  brut="$(sed -n 's/^built=//p' "$RELEASE" | head -1)"
  [[ -n "$brut" ]] || return 1
  date -u -d "$brut" +%s 2>/dev/null
}

iso() { date -u -d "@$1" '+%Y-%m-%d %H:%M' 2>/dev/null; }

# « oui », « non », ou vide quand la question n'a pas de réponse — timedatectl
# a besoin du bus, qui n'existe pas dans un chroot ni dans un test.
ntp_synchronise() {
  [[ -n "$NTP_FORCE" ]] && { printf '%s' "$NTP_FORCE"; return; }
  local v
  v="$(timedatectl show -p NTPSynchronized --value 2>/dev/null)"
  case "$v" in
    yes) printf 'oui' ;;
    no)  printf 'non' ;;
    *)   printf '' ;;
  esac
}

regler() {
  if [[ -n "$REGLER" ]]; then
    $REGLER "$1"
  else
    date -u -s "@$1" >/dev/null 2>&1
  fi
}

# L'hôte de « bits_serveur= », sans schéma, ni port, ni chemin. Rend 1 quand il
# n'y en a pas, ou quand ce qui est écrit là n'a pas la forme d'un nom d'hôte :
# la ligne du noyau n'est pas une source sûre, et on ne met dans NTP= que ce
# qu'on a validé soi-même.
hote_bits() {
  local brut hote
  [[ -r "$CMDLINE" ]] || return 1
  brut="$(sed -n 's/.*[[:space:]]bits_serveur=\([^[:space:]]*\).*/\1/p' "$CMDLINE" 2>/dev/null | head -1)"
  [[ -n "$brut" ]] || brut="$(sed -n 's/^bits_serveur=\([^[:space:]]*\).*/\1/p' "$CMDLINE" 2>/dev/null | head -1)"
  [[ -n "$brut" ]] || return 1
  hote="${brut#*://}"; hote="${hote%%/*}"; hote="${hote%%:*}"
  # Le port HTTP de BITS ne dit rien du port NTP : on ne garde que l'hôte.
  # Rend 2 — et non 1 — quand le paramètre est là mais inutilisable : le
  # journal doit distinguer « pas de serveur BITS » de « serveur BITS illisible ».
  [[ "$hote" =~ ^[A-Za-z0-9]([A-Za-z0-9._-]*[A-Za-z0-9])?$ ]] || return 2
  printf '%s' "$hote"
}

# Les serveurs de temps effectivement configurés, pour le rapport.
serveurs_ntp() {
  local f="$DROPIN/killbit-bits.conf"
  if [[ -r "$f" ]]; then
    sed -n 's/^NTP=//p' "$f" | head -1
  else
    printf '%s' "$POOL"
  fi
}

# Comme killbit-bits.sh : ce mode rend TOUJOURS 0. Un serveur BITS absent, un
# /run en lecture seule ou un timesyncd qui refuse de repartir laissent le
# poste exactement dans l'état où il était — avec son plancher.
ntp() {
  local hote rc
  hote="$(hote_bits)" && rc=0 || rc=$?
  if (( rc == 2 )); then
    printf 'killbit-horloge : bits_serveur= illisible, serveurs de temps inchanges\n'
    return 0
  fi
  if (( rc != 0 )); then
    printf 'killbit-horloge : pas de bits_serveur= sur la ligne du noyau, serveurs de temps inchanges\n'
    return 0
  fi
  if ! mkdir -p "$DROPIN" 2>/dev/null; then
    printf 'killbit-horloge : %s non creable, serveurs de temps inchanges\n' "$DROPIN"
    return 0
  fi
  if ! printf '# Ecrit au demarrage par killbit-horloge.sh --ntp : le serveur de\n# temps est celui qui a servi l amorcage reseau. Le pool Debian reste\n# derriere, parce qu un NTP= renseigne annule FallbackNTP.\n[Time]\nNTP=%s %s\n' \
       "$hote" "$POOL" > "$DROPIN/killbit-bits.conf" 2>/dev/null; then
    printf 'killbit-horloge : ecriture de la surcharge timesyncd impossible, serveurs de temps inchanges\n'
    return 0
  fi
  # timesyncd est voulu par sysinit.target : il a déjà démarré quand cette
  # unité passe, et il a donc déjà lu sa configuration. D'où la relance.
  if ! $RELANCE >/dev/null 2>&1; then
    printf 'killbit-horloge : serveur de temps %s ecrit, mais la relance de timesyncd a echoue\n' "$hote"
    return 0
  fi
  printf 'killbit-horloge : serveur de temps %s (BITS), pool Debian derriere\n' "$hote"
  return 0
}

# Au-delà de ce nombre de jours APRÈS la construction, une horloge est tenue
# pour fautive : aucun poste de l'atelier n'est effacé un an après que l'image
# a été construite, alors qu'une pile morte rend volontiers 2099.
AVANCE_MAX_JOURS=400

plancher() {
  local ref now
  if ! ref="$(construction)"; then
    printf 'killbit-horloge : date de construction illisible (%s), horloge laissee telle quelle\n' "$RELEASE"
    return 0
  fi
  now="$(maintenant)"
  if (( now >= ref )); then
    printf 'killbit-horloge : horloge a %s UTC, posterieure a l image (%s UTC) : rien a faire\n' \
      "$(iso "$now")" "$(iso "$ref")"
    return 0
  fi
  printf 'killbit-horloge : horloge a %s UTC, anterieure de %s jours a l image : avancee a %s UTC\n' \
    "$(iso "$now")" "$(( (ref - now) / 86400 ))" "$(iso "$ref")"
  regler "$ref" || printf 'killbit-horloge : le reglage a echoue, l horloge reste a %s UTC\n' "$(iso "$now")"
  return 0
}

# Une ligne, assez courte pour survivre au « cut -c1-70 » du front. Quand
# l'horloge est fautive, le verdict passe DEVANT la date : une troncature peut
# alors manger la date, jamais le verdict — c'est la leçon de la ligne Wi-Fi,
# qui s'affichait « killbit verra : NON OPERATI ».
resume() {
  local ref now ntp
  now="$(maintenant)"
  ntp="$(ntp_synchronise)"
  if ! ref="$(construction)"; then
    printf '%s UTC -- image sans date de construction' "$(iso "$now")"
    return
  fi
  if (( now < ref )); then
    printf 'EN RETARD de %s j : HTTPS impossible (%s UTC)' \
      "$(( (ref - now) / 86400 ))" "$(date -u -d "@$now" '+%Y-%m-%d' 2>/dev/null)"
    return
  fi
  if (( now - ref > AVANCE_MAX_JOURS * 86400 )); then
    printf 'EN AVANCE de %s j : HTTPS impossible (%s UTC)' \
      "$(( (now - ref) / 86400 ))" "$(date -u -d "@$now" '+%Y-%m-%d' 2>/dev/null)"
    return
  fi
  case "$ntp" in
    oui) printf '%s UTC, synchronisee (NTP)' "$(iso "$now")" ;;
    *)   printf '%s UTC, plancher de l image' "$(iso "$now")" ;;
  esac
}

complet() {
  local ref now ntp
  now="$(maintenant)"
  ntp="$(ntp_synchronise)"
  printf '  heure systeme : %s UTC\n' "$(iso "$now")"
  if ref="$(construction)"; then
    printf '  image construite le : %s UTC\n' "$(iso "$ref")"
  else
    printf '  image construite le : illisible (%s)\n' "$RELEASE"
  fi
  printf '  synchronisation NTP : %s\n' "${ntp:-inconnue}"
  printf '  serveurs de temps : %s\n' "$(serveurs_ntp)"
  printf '  verdict    : %s\n' "$(resume)"
  printf '  consequence : une horloge anterieure au certificat du serveur fait\n'
  printf '    echouer la remontee de killbit (libcurl 60), et le passage sort en\n'
  printf '    code 1 sans rien effacer.\n'
}

case "${1:-}" in
  --plancher) plancher ;;
  --ntp)      ntp ;;
  --complet)  complet ;;
  ''|--resume) resume; printf '\n' ;;
  *) printf 'Usage : %s [--plancher|--ntp|--resume|--complet]\n' "${0##*/}" >&2; exit 2 ;;
esac
