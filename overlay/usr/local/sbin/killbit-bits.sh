#!/usr/bin/env bash
# Remontee de l'etat du poste au serveur BITS, pour l'onglet « Postes » de son
# interface web. N'est utilisee QUE sur un poste demarre par le reseau depuis
# BITS : le menu PXE ajoute « bits_serveur=http://<adresse> » a la ligne du
# noyau. Sur une cle USB, ce parametre est absent et ce script ne fait rien.
#
# Regle unique et non negociable : CE SCRIPT NE DOIT JAMAIS GENER L'EFFACEMENT.
# Il rend toujours 0, il ne parle jamais sur la sortie standard, et curl est
# borne a 5 secondes. Un serveur BITS eteint, lent ou qui repond 400 ne change
# rien a ce que fait killbit.
#
# Usage :
#   killbit-bits.sh <machine> <etat> [progression] [message] [resultat]
#     machine     identifiant du poste, celui que l'operateur a saisi
#     etat        etape en cours, 80 caracteres au plus
#     progression entier 0 a 100, facultatif — omis si on ne le connait pas
#     message     detail libre, 200 caracteres au plus, facultatif
#     resultat    « succès » ou « échec », seulement au dernier envoi
#
# KILLBIT_BITS_CMDLINE permet de pointer ailleurs que /proc/cmdline : c'est ce
# dont se sert tests/bits-etat-test.sh.
set -uo pipefail

CMDLINE="${KILLBIT_BITS_CMDLINE:-/proc/cmdline}"
DELAI=5

# Toute sortie anticipee est un succes : l'appelant ne doit jamais avoir a
# distinguer « pas de serveur BITS » d'une panne.
[[ $# -ge 2 ]] || exit 0

serveur="$(sed -n 's/.*[[:space:]]bits_serveur=\([^[:space:]]*\).*/\1/p' "$CMDLINE" 2>/dev/null | head -1)"
# Le parametre peut etre le premier de la ligne, sans espace devant.
[[ -n "$serveur" ]] || serveur="$(sed -n 's/^bits_serveur=\([^[:space:]]*\).*/\1/p' "$CMDLINE" 2>/dev/null | head -1)"
[[ -n "$serveur" ]] || exit 0
# Une ligne de commande de noyau n'est pas une source sure : on n'envoie qu'a
# une adresse qui a la forme attendue, et on ne suit aucune redirection.
[[ "$serveur" =~ ^https?://[A-Za-z0-9._~-]+(:[0-9]{1,5})?(/[A-Za-z0-9._~/-]*)?$ ]] || exit 0
serveur="${serveur%/}"

# Echappement JSON : seuls les deux caracteres qui casseraient la chaine, plus
# le retrait des caracteres de controle. Les champs viennent de l'identifiant
# saisi et de la sortie de killbit, pas d'un humain qui ecrit du JSON.
echappe() {
  printf '%s' "$1" | tr -d '\000-\037' | sed 's/\\/\\\\/g; s/"/\\"/g'
}
tronque() { printf '%.*s' "$2" "$1"; }

# Le serveur refuse (400) une machine hors de ^[A-Za-z0-9._:-]{1,64}$. On
# retire ce qui n'y est pas plutot que d'envoyer une requete qui sera rejetee ;
# si plus rien ne reste, on n'envoie pas du tout.
machine="$(printf '%s' "$1" | tr -cd 'A-Za-z0-9._:-')"
machine="$(tronque "$machine" 64)"
[[ -n "$machine" ]] || exit 0

etat="$(echappe "$(tronque "$2" 80)")"
[[ -n "$etat" ]] || exit 0
progression="${3:-}"
message="${4:-}"
resultat="${5:-}"

corps="{\"machine\":\"$machine\",\"source\":\"Killbit\",\"etat\":\"$etat\""
# Entier 0 a 100 seulement. Une progression inventee vaut moins que pas de
# progression du tout : si killbit n'en affiche pas, ce champ est omis.
if [[ "$progression" =~ ^[0-9]{1,3}$ ]] && [[ "$progression" -le 100 ]]; then
  corps+=",\"progression\":$progression"
fi
[[ -n "$message" ]]  && corps+=",\"message\":\"$(echappe "$(tronque "$message" 200)")\""
[[ -n "$resultat" ]] && corps+=",\"resultat\":\"$(echappe "$(tronque "$resultat" 32)")\""
corps+="}"

curl -fsS -m "$DELAI" --no-keepalive \
  -X POST \
  -H 'Content-Type: application/json' \
  -H 'X-BITS-Requete: 1' \
  -d "$corps" \
  "$serveur/api/postes/etat" >/dev/null 2>&1

exit 0
