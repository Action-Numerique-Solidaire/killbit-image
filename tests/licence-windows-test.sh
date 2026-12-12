#!/usr/bin/env bash
# Verifie la lecture de la licence Windows du firmware, sur des tables ACPI
# fabriquees pour l'occasion.
#
# Pourquoi un test : la cle OEM d'un poste est dans la table ACPI MSDM, et
# c'est la SEULE occasion de la relever — apres l'effacement, un poste
# d'avant Windows 8 n'a plus que son etiquette collee. Une lecture qui se
# tromperait d'offset afficherait une cle fausse sans que rien ne le signale,
# et l'atelier ne s'en apercevrait qu'au moment de reinstaller.
#
# Ce test ne demande ni machine virtuelle ni materiel : KILLBIT_MSDM et
# KILLBIT_SLIC pointent sur des fichiers de synthese. La structure reproduite
# est celle relevee octet par octet sur une machine Dell :
#   36 octets d'en-tete ACPI, puis la structure SLS dont le champ de longueur
#   est a l'offset 52 ; la cle occupe les derniers octets, en ASCII.
#
# Usage : tests/licence-windows-test.sh
set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
INV="$SCRIPT_DIR/../overlay/usr/local/sbin/killbit-inventaire.sh"
[[ -x "$INV" ]] || { echo "ERREUR : introuvable ou non executable : $INV" >&2; exit 1; }
command -v python3 >/dev/null || { echo "ERREUR : python3 absent" >&2; exit 1; }

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

echecs=0
verifie() {
  if [[ "$2" == "$3" ]]; then
    printf '  OK       %s\n' "$1"
  else
    printf '  ECHEC    %s\n           attendu : %s\n           obtenu  : %s\n' "$1" "$3" "$2"
    echecs=$((echecs + 1))
  fi
}

# Fabrique une table MSDM contenant la cle donnee. longueur_declaree permet de
# fabriquer une table incoherente, pour verifier que le script ne se contente
# pas de lire les 29 derniers octets.
msdm() {
  python3 - "$WORK/MSDM" "$1" "${2:-}" <<'PY'
import struct, sys
chemin, cle = sys.argv[1], sys.argv[2].encode()
declaree = int(sys.argv[3]) if len(sys.argv) > 3 and sys.argv[3] else len(cle)
entete = b"MSDM" + struct.pack("<I", 36 + 20 + len(cle)) + bytes([3, 0x23])
entete += b"DELL  " + b"CBX3    " + struct.pack("<I", 1) + b"AMI " + struct.pack("<I", 0x13)
assert len(entete) == 36, len(entete)
sls = struct.pack("<IIII", 1, 0, 1, 0) + struct.pack("<I", declaree)
open(chemin, "wb").write(entete + sls + cle)
PY
}
sans_msdm() { rm -f "$WORK/MSDM"; }
slic()      { printf 'SLIC%372s' "" > "$WORK/SLIC"; }
sans_slic() { rm -f "$WORK/SLIC"; }

licence() {
  KILLBIT_MSDM="$WORK/MSDM" KILLBIT_SLIC="$WORK/SLIC" "$INV" --licence
}

CLE="BXT4M-NQVW7-2HDPK-CJF9R-TVM8G"

echo "--- table MSDM valide ---"
sans_slic
msdm "$CLE"
verifie "la cle est rendue telle quelle" "$(licence)" "licence OEM dans le firmware (MSDM) : $CLE"

echo "--- la longueur declaree fait foi, pas « les 29 derniers octets » ---"
# Table dont la cle est suivie de remplissage : lire la fin du fichier
# donnerait n'importe quoi, lire la longueur declaree donne la cle.
msdm "$CLE"
printf 'XXXXXXXX' >> "$WORK/MSDM"
verifie "octets excedentaires : table declaree illisible plutot qu_une fausse cle" \
  "$(licence)" "table MSDM presente mais illisible (29 octets declares)"

echo "--- table MSDM sans cle exploitable ---"
msdm "PAS-UNE-CLE"
verifie "contenu hors format : signale, pas affiche" \
  "$(licence)" "table MSDM presente mais illisible (11 octets declares)"
msdm "$CLE" 999
verifie "longueur declaree absurde : repli sur 29 octets" "$(licence)" \
  "licence OEM dans le firmware (MSDM) : $CLE"

echo "--- pas de MSDM, mais un marqueur SLIC ---"
sans_msdm; slic
verifie "SLIC seul : poste Windows 7, cle sur l_etiquette" "$(licence)" \
  "marqueur OEM SLIC (Windows 7 ou anterieur), sans cle -- la cle est sur l_etiquette collee au poste, la relever avant de reconditionner"

echo "--- ni l_un ni l_autre ---"
sans_msdm; sans_slic
verifie "aucune table : dit clairement qu_il n_y a rien" "$(licence)" \
  "aucune licence dans le firmware (ni MSDM ni SLIC)"

echo "--- la licence figure dans le resume et le rapport complet ---"
msdm "$CLE"
resume="$(KILLBIT_MSDM="$WORK/MSDM" KILLBIT_SLIC="$WORK/SLIC" "$INV" --resume | grep '^Windows')"
verifie "ligne Windows du resume" "$resume" "Windows : OEM (MSDM) : $CLE"
# Dans un fichier plutot que dans un tube : « grep -q » sort des qu'il a
# trouve, le rapport prend un SIGPIPE, et « pipefail » ferait echouer le test
# sur un succes.
KILLBIT_MSDM="$WORK/MSDM" KILLBIT_SLIC="$WORK/SLIC" "$INV" --complet > "$WORK/complet.txt" 2>/dev/null || true
if grep -q "$CLE" "$WORK/complet.txt"; then
  printf '  OK       la cle figure dans le rapport complet\n'
else
  printf '  ECHEC    la cle ne figure pas dans le rapport complet\n'
  echecs=$((echecs + 1))
fi

echo
if [[ "$echecs" -eq 0 ]]; then
  echo "[licence-windows-test] OK : la licence du firmware est lue, et jamais inventee"
else
  echo "[licence-windows-test] ECHEC : $echecs controle(s) en defaut"
  exit 1
fi
