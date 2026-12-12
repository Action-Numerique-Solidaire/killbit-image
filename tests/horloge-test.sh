#!/usr/bin/env bash
# Verifie le plancher d'horloge et son verdict, sans jamais toucher a l'heure
# de la machine qui fait tourner le test.
#
# Pourquoi un test : une horloge dans le passe fait echouer la verification du
# certificat du serveur, killbit sort en code 1 et aucun disque n'est efface —
# c'est la panne du 2026-12-12 a l'atelier, et elle ne dit son nom nulle part.
# Le plancher est donc le seul filet hors ligne de l'image, et deux fautes y
# seraient invisibles : un plancher qui RECULE une horloge juste (une machine
# qui aurait la bonne heure se retrouverait a la date de construction), et un
# verdict tronque par le « cut -c1-70 » du front, qui laisserait croire que
# tout va bien.
#
# Les trois variables qui rendent cela testable : KILLBIT_HORLOGE_MAINTENANT
# impose l'heure, KILLBIT_HORLOGE_REGLER remplace « date -s » par une commande
# qui ne fait qu'ecrire ce qu'elle aurait regle, KILLBIT_RELEASE pointe sur un
# faux fichier d'identite d'image.
#
# Usage : tests/horloge-test.sh
set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
HOR="$SCRIPT_DIR/../overlay/usr/local/sbin/killbit-horloge.sh"
INV="$SCRIPT_DIR/../overlay/usr/local/sbin/killbit-inventaire.sh"
[[ -x "$HOR" ]] || { echo "ERREUR : introuvable ou non executable : $HOR" >&2; exit 1; }

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

CONSTRUCTION="2026-12-12T10:30:48Z"
REF="$(date -u -d "$CONSTRUCTION" +%s)"
printf 'url=essai\nbuilt=%s\n' "$CONSTRUCTION" > "$WORK/release"

# Le faux « date -s » : il ecrit l'epoch qu'on lui demande de regler, et rien
# d'autre. Son fichier est vide quand le plancher n'a pas touche a l'horloge.
cat > "$WORK/regler" <<'EOF'
#!/bin/sh
printf '%s\n' "$1" >> "$REGLAGES"
EOF
chmod +x "$WORK/regler"

echecs=0
verifie() {
  if [[ "$2" == "$3" ]]; then
    printf '  OK       %s\n' "$1"
  else
    printf '  ECHEC    %s\n           attendu : %s\n           obtenu  : %s\n' "$1" "$3" "$2"
    echecs=$((echecs + 1))
  fi
}
verifie_contient() {
  if [[ "$2" == *"$3"* ]]; then
    printf '  OK       %s\n' "$1"
  else
    printf '  ECHEC    %s\n           attendu de trouver : %s\n           dans                : %s\n' "$1" "$3" "$2"
    echecs=$((echecs + 1))
  fi
}

# Rend ce que le plancher aurait regle : l'epoch, ou rien.
plancheur() {
  local quand="$1"
  : > "$WORK/reglages"
  REGLAGES="$WORK/reglages" KILLBIT_RELEASE="$WORK/release" \
    KILLBIT_HORLOGE_MAINTENANT="$quand" KILLBIT_HORLOGE_REGLER="$WORK/regler" \
    "$HOR" --plancher > "$WORK/dit" 2>&1
  tr -d '\n' < "$WORK/reglages"
}
resume() {
  KILLBIT_RELEASE="$WORK/release" KILLBIT_HORLOGE_MAINTENANT="$1" \
    KILLBIT_HORLOGE_NTP="${2:-}" "$HOR" --resume
}

echo "[horloge-test] le plancher"
verifie "horloge de 2016 : avancee a la date de construction" \
  "$(plancheur "$(date -u -d 2016-03-01 +%s)")" "$REF"
verifie "horloge d une seconde avant l image : avancee" \
  "$(plancheur "$((REF - 1))")" "$REF"
# Le cas qui compte : une machine a l'heure juste ne doit PAS etre reculee.
verifie "horloge a l heure juste : laissee telle quelle" \
  "$(plancheur "$((REF + 864000))")" ""
verifie "horloge pile a la date de construction : laissee telle quelle" \
  "$(plancheur "$REF")" ""
verifie "horloge de 2099 : laissee telle quelle (on ne recule jamais)" \
  "$(plancheur "$(date -u -d 2099-01-01 +%s)")" ""

# Sans date de construction lisible, il n'y a pas de plancher : on ne touche a
# rien, et surtout on ne bloque pas le demarrage.
printf 'url=essai\n' > "$WORK/release-muet"
: > "$WORK/reglages"
REGLAGES="$WORK/reglages" KILLBIT_RELEASE="$WORK/release-muet" \
  KILLBIT_HORLOGE_MAINTENANT="$(date -u -d 2016-03-01 +%s)" \
  KILLBIT_HORLOGE_REGLER="$WORK/regler" "$HOR" --plancher > "$WORK/dit-muet" 2>&1
rc=$?
verifie "image sans « built= » : aucun reglage" "$(tr -d '\n' < "$WORK/reglages")" ""
verifie "image sans « built= » : le script rend tout de meme 0" "$rc" "0"
verifie_contient "image sans « built= » : le journal le dit" \
  "$(cat "$WORK/dit-muet")" "illisible"

echo
echo "[horloge-test] le verdict"
verifie_contient "horloge de 2016 : le retard est annonce" \
  "$(resume "$(date -u -d 2016-03-01 +%s)" non)" "EN RETARD de 3938 j"
verifie_contient "horloge de 2016 : la consequence est annoncee" \
  "$(resume "$(date -u -d 2016-03-01 +%s)" non)" "HTTPS impossible"
verifie_contient "horloge de 2099 : l avance est annoncee" \
  "$(resume "$(date -u -d 2099-01-01 +%s)" non)" "EN AVANCE de"
verifie_contient "horloge juste et NTP en marche : synchronisee" \
  "$(resume "$((REF + 3600))" oui)" "synchronisee (NTP)"
verifie_contient "horloge juste sans NTP : le plancher est nomme" \
  "$(resume "$((REF + 3600))" non)" "plancher de l image"
# Deux mois apres la construction, sans NTP, le verdict ne doit pas crier au
# loup : le plancher tient encore, les certificats du serveur durent 90 jours.
verifie_contient "deux mois apres la construction, sans NTP : pas d alarme" \
  "$(resume "$((REF + 60 * 86400))" non)" "plancher de l image"

echo
echo "[horloge-test] la ligne du front"
# Le front coupe le resume de l'inventaire a 70 colonnes. Le verdict doit
# survivre a cette coupe, quelle que soit l'horloge.
for quand in "2016-03-01" "2099-01-01" "2026-12-12 15:00"; do
  e="$(date -u -d "$quand" +%s)"
  ligne="$(KILLBIT_HORLOGE="$HOR" KILLBIT_RELEASE="$WORK/release" \
    KILLBIT_HORLOGE_MAINTENANT="$e" KILLBIT_HORLOGE_NTP=non \
    "$INV" --resume | grep '^Horloge')"
  if [[ "${#ligne}" -le 70 && "$ligne" == *"UTC"* ]]; then
    printf '  OK       %-16s %s (%s colonnes)\n' "$quand" "$ligne" "${#ligne}"
  else
    printf '  ECHEC    %-16s ligne de %s colonnes, tronquee par le front : %s\n' \
      "$quand" "${#ligne}" "$ligne"
    echecs=$((echecs + 1))
  fi
done

# Le rapport complet porte la section, et l'explication qui va avec : c'est ce
# qui sera en tete du journal du passage.
complet="$(KILLBIT_HORLOGE="$HOR" KILLBIT_RELEASE="$WORK/release" \
  KILLBIT_HORLOGE_MAINTENANT="$(date -u -d 2016-03-01 +%s)" KILLBIT_HORLOGE_NTP=non \
  "$HOR" --complet)"
verifie_contient "rapport complet : l heure systeme" "$complet" "heure systeme"
verifie_contient "rapport complet : la date de construction" "$complet" "image construite le"
verifie_contient "rapport complet : la consequence pour killbit" "$complet" "code 1"

# --- le serveur de temps pris sur la ligne du noyau -------------------------
# Un poste amorce en PXE sur un reseau ferme n_a aucun pool Debian joignable :
# le seul serveur de temps qui reponde est celui qui lui a servi l_amorcage.
# Quatre fautes seraient invisibles sans ce test : ne rien ecrire du tout, un
# « NTP= » qui remplace le pool au lieu de passer devant (un serveur BITS muet
# priverait alors le poste d_une heure qu_il avait), une valeur de la ligne du
# noyau recopiee sans controle, et un echec — /run en lecture seule, timesyncd
# qui refuse de repartir — qui ferait sortir l_unite en erreur au demarrage.
echo
echo "[horloge-test] le serveur de temps"

ntp_sur() {   # $1 = contenu de la ligne du noyau ; rend la sortie du mode --ntp
  local d="$WORK/ntp-$2"
  printf '%s\n' "$1" > "$WORK/cmdline-$2"
  KILLBIT_HORLOGE_CMDLINE="$WORK/cmdline-$2" KILLBIT_HORLOGE_DROPIN="$d" \
    KILLBIT_HORLOGE_RELANCE=true "$HOR" --ntp
}

sortie="$(ntp_sur 'BOOT_IMAGE=/vmlinuz bits_serveur=http://192.168.42.1:8080/x ip=dhcp' pxe)"
verifie_contient "l hote de bits_serveur= est retenu" "$sortie" "192.168.42.1"
conf="$(cat "$WORK/ntp-pxe/killbit-bits.conf" 2>/dev/null || true)"
ligne_ntp="$(printf '%s' "$conf" | sed -n 's/^NTP=//p')"
verifie "le serveur de BITS passe en tete, sans son port HTTP" \
  "${ligne_ntp%% *}" "192.168.42.1"
verifie "le pool Debian reste derriere, dans la meme liste" \
  "$(printf '%s' "$ligne_ntp" | tr ' ' '\n' | grep -c 'debian.pool.ntp.org')" "4"
verifie_contient "la surcharge se declare dans [Time]" "$conf" "[Time]"

# Une cle USB n_a pas de « bits_serveur= » : on ne touche a rien, et surtout
# pas pour ecrire un « NTP= » vide qui annulerait le pool.
sortie="$(ntp_sur 'BOOT_IMAGE=/vmlinuz quiet splash' usb)"
verifie_contient "sans bits_serveur=, rien n est change" "$sortie" "pas de bits_serveur="
verifie "sans bits_serveur=, aucune surcharge n est ecrite" \
  "$([[ -e "$WORK/ntp-usb/killbit-bits.conf" ]] && echo ecrite || echo absente)" "absente"

# La ligne du noyau n_est pas une source sure : ce qui n_a pas la forme d_un
# nom d_hote ne va pas dans NTP=.
sortie="$(ntp_sur 'bits_serveur=http://192.168.42.1;rm_-rf_/ ip=dhcp' hostile)"
verifie_contient "une valeur qui n est pas un nom d hote est refusee" "$sortie" "illisible"
verifie "une valeur refusee n ecrit aucune surcharge" \
  "$([[ -e "$WORK/ntp-hostile/killbit-bits.conf" ]] && echo ecrite || echo absente)" "absente"

# Un echec de relance ne doit pas faire sortir l_unite en erreur : le poste
# garde son plancher, et le journal dit pourquoi.
printf 'bits_serveur=http://192.168.42.1\n' > "$WORK/cmdline-relance"
sortie="$(KILLBIT_HORLOGE_CMDLINE="$WORK/cmdline-relance" KILLBIT_HORLOGE_DROPIN="$WORK/ntp-relance" \
  KILLBIT_HORLOGE_RELANCE=false "$HOR" --ntp)" && rc=0 || rc=$?
verifie "une relance ratee rend quand meme 0" "$rc" "0"
verifie_contient "une relance ratee se dit dans le journal" "$sortie" "relance"

# /run en lecture seule, ou un chemin impossible : meme regle.
sortie="$(KILLBIT_HORLOGE_CMDLINE="$WORK/cmdline-relance" KILLBIT_HORLOGE_DROPIN="$WORK/release/impossible" \
  KILLBIT_HORLOGE_RELANCE=true "$HOR" --ntp)" && rc=0 || rc=$?
verifie "un dossier de surcharge impossible rend quand meme 0" "$rc" "0"
verifie_contient "un dossier impossible se dit dans le journal" "$sortie" "inchanges"

# Le rapport complet nomme les serveurs effectivement configures : c_est ce
# qu_on lira dans le journal du passage pour comprendre d_ou vient l_heure.
complet="$(KILLBIT_RELEASE="$WORK/release" KILLBIT_HORLOGE_DROPIN="$WORK/ntp-pxe" \
  KILLBIT_HORLOGE_NTP=oui "$HOR" --complet)"
verifie_contient "rapport complet : les serveurs de temps" "$complet" "192.168.42.1"

echo
if [[ "$echecs" -eq 0 ]]; then
  echo "[horloge-test] OK : le plancher avance sans jamais reculer, le verdict se lit en entier, et le serveur de temps vient de BITS"
else
  echo "[horloge-test] ECHEC : $echecs controle(s) en defaut"
  exit 1
fi
