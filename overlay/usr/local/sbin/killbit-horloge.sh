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
# Le plancher ne RECULE jamais l'horloge, et il n'écrit pas dans l'horloge
# matérielle du poste : il avance l'heure système, rien d'autre.
#
# Usage :
#   killbit-horloge.sh --plancher   avance l'heure si elle précède l'image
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
  printf '  verdict    : %s\n' "$(resume)"
  printf '  consequence : une horloge anterieure au certificat du serveur fait\n'
  printf '    echouer la remontee de killbit (libcurl 60), et le passage sort en\n'
  printf '    code 1 sans rien effacer.\n'
}

case "${1:-}" in
  --plancher) plancher ;;
  --complet)  complet ;;
  ''|--resume) resume; printf '\n' ;;
  *) printf 'Usage : %s [--plancher|--resume|--complet]\n' "${0##*/}" >&2; exit 2 ;;
esac
