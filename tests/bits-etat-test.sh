#!/usr/bin/env bash
# Verifie la remontee d'etat vers le serveur BITS : killbit-bits.sh envoie
# bien ce que l'API attend, et surtout il se TAIT quand il le doit.
#
# Ce test ne demande ni machine virtuelle ni image : un faux serveur BITS en
# python ecoute sur la boucle locale et note ce qu'il recoit. Ce qui est
# verifie :
#   - rien n'est envoye sans « bits_serveur= » sur la ligne du noyau (cle USB) ;
#   - rien n'est envoye vers une adresse qui n'a pas la forme attendue ;
#   - les deux en-tetes exiges sont presents, dont X-BITS-Requete ;
#   - le corps JSON porte les champs attendus, et seulement eux ;
#   - les champs trop longs sont tronques, l'identifiant est nettoye ;
#   - une progression absente ou absurde n'est pas envoyee ;
#   - un serveur injoignable ne fait pas echouer le script — c'est la regle
#     qui compte le plus : la remontee ne doit jamais gener un effacement.
#
# Usage : tests/bits-etat-test.sh
set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BITS="$SCRIPT_DIR/../overlay/usr/local/sbin/killbit-bits.sh"
[[ -x "$BITS" ]] || { echo "ERREUR : introuvable ou non executable : $BITS" >&2; exit 1; }
command -v python3 >/dev/null || { echo "ERREUR : python3 absent" >&2; exit 1; }

WORK="$(mktemp -d)"
RECU="$WORK/recu.txt"
srv_pid=""
nettoyer() {
  [[ -n "$srv_pid" ]] && kill "$srv_pid" 2>/dev/null
  rm -rf "$WORK"
}
trap nettoyer EXIT

echecs=0
verifie() {
  if [[ "$2" == "$3" ]]; then
    printf '  OK       %s\n' "$1"
  else
    printf '  ECHEC    %s\n           attendu : %s\n           obtenu  : %s\n' "$1" "$3" "$2"
    echecs=$((echecs + 1))
  fi
}

cat > "$WORK/serveur.py" <<'PY'
import json, sys
from http.server import BaseHTTPRequestHandler, HTTPServer

journal = open(sys.argv[2], "a", buffering=1)

class H(BaseHTTPRequestHandler):
    def do_POST(self):
        n = int(self.headers.get("Content-Length", 0))
        corps = self.rfile.read(n).decode("utf-8", "replace")
        journal.write(json.dumps({
            "chemin": self.path,
            "type": self.headers.get("Content-Type"),
            "bits": self.headers.get("X-BITS-Requete"),
            "corps": corps,
        }) + "\n")
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.end_headers()
        self.wfile.write(b'{"poste":"aa:bb:cc:dd:ee:ff"}')
    def log_message(self, *a):
        pass

HTTPServer(("127.0.0.1", int(sys.argv[1])), H).serve_forever()
PY

PORT="$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1]); s.close()')"
python3 "$WORK/serveur.py" "$PORT" "$RECU" &
srv_pid=$!
for _ in $(seq 50); do
  (exec 3<>"/dev/tcp/127.0.0.1/$PORT") 2>/dev/null && break
  sleep 0.1
done

echo "[bits-etat-test] faux serveur BITS sur 127.0.0.1:$PORT"

cmdline() { printf '%s\n' "$1" > "$WORK/cmdline"; : > "$RECU"; }
envoie() { KILLBIT_BITS_CMDLINE="$WORK/cmdline" "$BITS" "$@"; }
champ() { python3 -c 'import json,sys; print(json.loads(json.loads(sys.stdin.readline())["corps"]).get(sys.argv[1], ""))' "$1" < "$RECU"; }
entete() { python3 -c 'import json,sys; print(json.loads(sys.stdin.readline()).get(sys.argv[1], ""))' "$1" < "$RECU"; }
recues() { grep -c . "$RECU" 2>/dev/null || true; }

echo "--- cle USB : aucun bits_serveur, donc aucun envoi ---"
cmdline "boot=live components quiet"
envoie "21062200075" "Inventaire" 5
verifie "aucune requete sans bits_serveur" "$(recues)" "0"
verifie "code de retour" "$?" "0"

echo "--- adresse mal formee : aucun envoi ---"
cmdline "boot=live bits_serveur=file:///etc/shadow"
envoie "21062200075" "Inventaire"
verifie "adresse non http(s) ignoree" "$(recues)" "0"
cmdline "boot=live bits_serveur=http://192.168.42.1/\$(reboot)"
envoie "21062200075" "Inventaire"
verifie "adresse avec caracteres interdits ignoree" "$(recues)" "0"

BASE="boot=live components bits_serveur=http://127.0.0.1:$PORT nfsroot=10.0.0.1:/srv"

echo "--- envoi nominal ---"
cmdline "$BASE"
envoie "21062200075" "Effacement /dev/sda" 42 "passe 1/1"
verifie "une requete recue"      "$(recues)"           "1"
verifie "chemin"                 "$(entete chemin)"    "/api/postes/etat"
verifie "en-tete X-BITS-Requete" "$(entete bits)"      "1"
verifie "en-tete Content-Type"   "$(entete type)"      "application/json"
verifie "machine"                "$(champ machine)"    "21062200075"
verifie "source"                 "$(champ source)"     "Killbit"
verifie "etat"                   "$(champ etat)"       "Effacement /dev/sda"
verifie "progression"            "$(champ progression)" "42"
verifie "message"                "$(champ message)"    "passe 1/1"
verifie "resultat absent"        "$(champ resultat)"   ""

echo "--- dernier envoi, avec resultat ---"
cmdline "$BASE"
envoie "21062200075" "Termine" 100 "code 0" "succès"
verifie "resultat" "$(champ resultat)" "succès"

echo "--- progression absente ou absurde : champ omis ---"
cmdline "$BASE"
envoie "21062200075" "Effacement"
verifie "progression omise quand inconnue" "$(champ progression)" ""
cmdline "$BASE"
envoie "21062200075" "Effacement" "mille"
verifie "progression non numerique omise" "$(champ progression)" ""
cmdline "$BASE"
envoie "21062200075" "Effacement" "150"
verifie "progression hors bornes omise" "$(champ progression)" ""

echo "--- bornes et nettoyage des champs ---"
cmdline "$BASE"
envoie "21062200075" "$(printf 'E%.0s' $(seq 200))"
verifie "etat tronque a 80" "$(champ etat | wc -c)" "81"
cmdline "$BASE"
envoie "21062200075" "Effacement" "" "$(printf 'M%.0s' $(seq 400))"
verifie "message tronque a 200" "$(champ message | wc -c)" "201"
cmdline "$BASE"
envoie 'id "avec" des \ guillemets' "Inventaire"
verifie "identifiant nettoye" "$(champ machine)" "idavecdesguillemets"
cmdline "$BASE"
envoie "21062200075" 'etat "avec" un \ antislash'
verifie "etat echappe sans casser le JSON" "$(champ etat)" 'etat "avec" un \ antislash'
cmdline "$BASE"
envoie "???" "Inventaire"
verifie "identifiant vide apres nettoyage : aucun envoi" "$(recues)" "0"

echo "--- serveur injoignable : le script rend 0 quand meme ---"
kill "$srv_pid" 2>/dev/null; srv_pid=""
sleep 0.3
cmdline "$BASE"
set +e
debut="$(date +%s)"
envoie "21062200075" "Effacement" 10
rc=$?
duree=$(( $(date +%s) - debut ))
set -e
verifie "code de retour sur serveur mort" "$rc" "0"
if [[ "$duree" -le 6 ]]; then
  printf '  OK       rendu en %ss, sous le delai de 5 s de curl\n' "$duree"
else
  printf '  ECHEC    rendu en %ss : la remontee retarderait l_effacement\n' "$duree"
  echecs=$((echecs + 1))
fi

echo
if [[ "$echecs" -eq 0 ]]; then
  echo "[bits-etat-test] OK : la remontee envoie ce qu_il faut, et se tait quand il le faut"
else
  echo "[bits-etat-test] ECHEC : $echecs controle(s) en defaut"
  exit 1
fi
