#!/usr/bin/env bash
# Vérifie que l'image guidée affiche réellement son front ncurses sur tty1 et
# qu'il réagit à la saisie d'un identifiant.
#
# Un contrôle de contenu ne peut pas voir ce défaut : les fichiers peuvent tous
# être là et la console rester noire — .bash_profile qui n'enchaîne pas, dialog
# qui ne s'ouvre pas, front qui sort aussitôt. On regarde donc l'écran.
#
# Le verdict est automatique, sans OCR : dialog peint le fond de l'écran en
# bleu VGA sur toute sa surface, ce qu'une console en texte ne fait jamais. On
# compte donc les pixels bleus, puis on vérifie que l'écran CHANGE après la
# saisie — c'est ce qui distingue un front vivant d'une image figée.
#
# Troisième contrôle, et c'est le plus important : l'effacement ne doit PAS
# partir tout seul. Le front affiche le récapitulatif et attend une validation
# formelle — il n'y a plus de décompte. Le test vérifie donc les deux sens :
# l'écran reste bleu tant qu'on ne valide pas, puis le bleu quitte l'écran
# quand « Effacer maintenant » est choisi, parce que killbit prend la console.
# Un front qui partirait seul, comme un front qui ne partirait jamais, échoue
# ici. La machine virtuelle est coupée aussitôt après.
#
# Le premier écran n'est pas la saisie mais la CONFIGURATION du poste (mémoire,
# supports, licence Windows) : elle s'affiche avant qu'on demande quoi que ce
# soit, et le test la traverse comme le fera l'opérateur.
#
# Quatrième contrôle, depuis qu'il n'y a plus qu'une image : la sortie de
# secours. Ctrl+Alt+F2 doit donner une console utilisable, et Ctrl+Alt+F1
# ramener au front. « Utilisable » se vérifie sans OCR : l'invite de l'image
# écrit « killbit » en ROUGE VIF, ce qui ne peut apparaître que si l'autologin
# a abouti ET que .bashrc a été lu. Une invite de connexion, elle, serait
# blanche sur noir — et infranchissable, root n'ayant pas de mot de passe.
#
# Usage : tests/front-test.sh <image.iso> [dossier_de_sortie] [timeout_s]
set -Eeuo pipefail

ISO="${1:?Usage: front-test.sh <image.iso> [dossier_de_sortie] [timeout_s]}"
OUTDIR="${2:-$PWD/front-test-out}"
TIMEOUT="${3:-600}"
MARKER="KILLBIT-IMAGE-READY"
ID_TEST="21062200075"
# Part minimale de l'écran peinte en bleu pour conclure qu'un front dialog est
# affiché. Calibré sur l'image réelle : ~0,78 pour l'écran de saisie.
SEUIL_BLEU="${SEUIL_BLEU:-0.40}"
# Part de pixels qui doivent différer entre deux captures pour conclure que
# l'écran a changé.
SEUIL_DIFF="${SEUIL_DIFF:-0.02}"
# En dessous de cette part de bleu, dialog a quitté l'écran : killbit écrit en
# texte sur fond noir.
SEUIL_PARTI="${SEUIL_PARTI:-0.10}"
# Nombre minimal de pixels rouges pour conclure que l'invite « killbit » est
# affichee. Sept caracteres en 9x16 font un peu plus de mille pixels, dont un
# tiers environ allumes : quelques dizaines suffisent, et aucun autre element
# de cette image n'ecrit en rouge sur une console en texte.
SEUIL_ROUGE="${SEUIL_ROUGE:-50}"
# Secondes pendant lesquelles on ne touche a rien devant le recapitulatif. Le
# front n'ayant plus de decompte, l'ecran doit etre intact au bout. Large
# devant l'ancien decompte de 8 s, qui echouerait ici.
ATTENTE_SANS_TOUCHE="${ATTENTE_SANS_TOUCHE:-25}"

[[ -f "$ISO" ]] || { echo "ERREUR : introuvable : $ISO" >&2; exit 1; }
command -v qemu-system-x86_64 >/dev/null || { echo "ERREUR : qemu-system-x86_64 absent" >&2; exit 1; }
command -v socat >/dev/null || { echo "ERREUR : socat absent" >&2; exit 1; }
command -v python3 >/dev/null || { echo "ERREUR : python3 absent" >&2; exit 1; }

mkdir -p "$OUTDIR"
workdir="$(mktemp -d)"
log="$workdir/serie.log"
sock="$workdir/mon.sock"

# Un disque vierge, pour que le front ait quelque chose a proposer d'effacer :
# sans lui, il affiche « aucun support detecte » et le recapitulatif — l'ecran
# le plus important a verifier — n'est jamais atteint.
#
# La validation du recapitulatif lance killbit sur ce fichier, par construction
# du test : c'est un fichier creux dans un dossier temporaire, seul support
# branche a la machine virtuelle, efface a la sortie. Et la machine est coupee
# des que l'ecran a change.
#
# En pratique aucun octet n'est ecrit : la machine est isolee (restrict=on) et
# killbit contacte son serveur AVANT d'ecrire, puis s'arrete en code 1 s'il ne
# l'atteint pas. Mesure, pas suppose.
#
# « truncate » plutot que « qemu-img create » : un fichier creux en format brut
# suffit, n'occupe rien, et evite d'exiger qemu-utils, absent des runners
# GitHub, qui n'installent que qemu-system-x86.
truncate -s 8G "$workdir/disque.img"

qemu_args=(
  -m 2048 -smp 2
  -cdrom "$ISO"
  -drive "file=$workdir/disque.img,if=virtio,format=raw"
  -display none
  -serial "file:$log"
  -monitor "unix:$sock,server,nowait"
  -no-reboot
  # NIC en mode utilisateur : le front affiche l'adresse obtenue, et une image
  # sans réseau du tout ne ressemblerait pas à un poste d'atelier.
  #
  # « restrict=on » isole cette machine : elle reçoit bien une adresse du DHCP
  # interne de QEMU, mais ne joint ni l'hôte ni l'extérieur. Indispensable
  # depuis que le test laisse killbit démarrer : aucun rapport de poste fictif
  # ne doit atteindre le serveur de l'association.
  -nic "user,model=virtio-net-pci,restrict=on"
)
if [[ -w /dev/kvm ]]; then
  qemu_args+=(-enable-kvm -cpu host)
  echo "[front-test] KVM disponible"
else
  echo "[front-test] pas de KVM, emulation logicielle (plus lent)"
fi

qemu-system-x86_64 "${qemu_args[@]}" &
qemu_pid=$!
# shellcheck disable=SC2064
trap "kill $qemu_pid 2>/dev/null || true; rm -rf '$workdir'" EXIT

hmp() { printf '%s\n' "$1" | socat - "UNIX-CONNECT:$sock" >/dev/null 2>&1; }

# Frappe un texte au clavier du poste. La console de l'image est en AZERTY :
# « sendkey 2 » y produit « é ». Les chiffres passent donc par shift-<chiffre>,
# ce qui est aussi ce que fait l'opérateur sur le clavier du portable.
taper() {
  local texte="$1" i c
  for (( i=0; i<${#texte}; i++ )); do
    c="${texte:i:1}"
    case "$c" in
      [0-9])    hmp "sendkey shift-$c" ;;
      [A-Z])    hmp "sendkey shift-${c,,}" ;;
      [a-z])    hmp "sendkey $c" ;;
      *) echo "[front-test] caractere non gere : $c" >&2; return 1 ;;
    esac
    sleep 0.15
  done
}

capture() {
  local nom="$1"
  local ppm="$workdir/$nom.ppm"
  rm -f "$ppm"
  hmp "screendump $ppm"
  for _ in $(seq 1 20); do
    [[ -s "$ppm" ]] && { sleep 0.3; printf '%s' "$ppm"; return 0; }
    sleep 0.3
  done
  echo "[front-test] capture $nom impossible" >&2
  return 1
}

analyse() {
  python3 - "$@" <<'PY'
import sys

def lire(p):
    with open(p, 'rb') as f:
        data = f.read()
    # En-tête PPM binaire : P6, largeur, hauteur, valeur max, séparés par des
    # blancs, avec d'éventuels commentaires.
    champs, i = [], 2
    while len(champs) < 3:
        while i < len(data) and data[i:i+1].isspace():
            i += 1
        if data[i:i+1] == b'#':
            while data[i:i+1] not in (b'\n', b''):
                i += 1
            continue
        j = i
        while j < len(data) and not data[j:j+1].isspace():
            j += 1
        champs.append(int(data[i:j]))
        i = j
    i += 1
    w, h, _ = champs
    return w, h, data[i:i + w * h * 3]

mode = sys.argv[1]
if mode == 'bleu':
    w, h, px = lire(sys.argv[2])
    bleus = total = 0
    for k in range(0, len(px), 3):
        r, g, b = px[k], px[k+1], px[k+2]
        total += 1
        if b >= 110 and r <= 90 and g <= 90:
            bleus += 1
    print(f'{bleus/total:.4f} {w}x{h}')
elif mode == 'rouge':
    w, h, px = lire(sys.argv[2])
    rouges = total = 0
    for k in range(0, len(px), 3):
        r, g, b = px[k], px[k+1], px[k+2]
        total += 1
        if r >= 110 and g <= 90 and b <= 90:
            rouges += 1
    print(f'{rouges} {rouges/total:.4f} {w}x{h}')
elif mode == 'diff':
    w1, h1, a = lire(sys.argv[2])
    w2, h2, b = lire(sys.argv[3])
    if (w1, h1) != (w2, h2):
        print('1.0000 dimensions differentes')
        sys.exit(0)
    n = min(len(a), len(b))
    diff = sum(1 for k in range(0, n, 3) if a[k:k+3] != b[k:k+3])
    print(f'{diff/(n//3):.4f} {w1}x{h1}')
elif mode == 'png':
    # Les captures ne servent qu'a l'oeil humain : si PIL n'est pas la, on
    # recopie le PPM plutot que de faire echouer un test par ailleurs concluant.
    w, h, px = lire(sys.argv[2])
    try:
        from PIL import Image
    except ImportError:
        import shutil
        cible = sys.argv[3].rsplit('.', 1)[0] + '.ppm'
        shutil.copyfile(sys.argv[2], cible)
        print(cible)
    else:
        Image.frombytes('RGB', (w, h), px[:w*h*3]).save(sys.argv[3])
        print(sys.argv[3])
PY
}

# Comparaison de deux flottants, sans bc : il n'est pas garanti present.
sup() { python3 -c "import sys; sys.exit(0 if float(sys.argv[1]) >= float(sys.argv[2]) else 1)" "$1" "$2"; }

echo "[front-test] attente du marqueur (timeout ${TIMEOUT}s)"
deadline=$(( SECONDS + TIMEOUT ))
pret=0
while (( SECONDS < deadline )); do
  if ! kill -0 "$qemu_pid" 2>/dev/null; then
    echo "[front-test] QEMU s'est arrete avant le marqueur"; break
  fi
  if grep -qa "$MARKER" "$log" 2>/dev/null; then pret=1; break; fi
  sleep 3
done
(( pret == 1 )) || { echo "[front-test] ECHEC : marqueur absent"; tail -30 "$log"; exit 1; }
echo "[front-test] marqueur vu : $(grep -ha "$MARKER" "$log" | head -1)"

# Le marqueur vient de multi-user.target ; l'autologin puis dialog arrivent
# juste apres. On ATTEND que l'ecran devienne bleu au lieu de dormir un temps
# fixe : sous emulation, et surtout a plusieurs machines virtuelles en
# parallele sur un runner, un delai en dur est soit trop court, soit du temps
# perdu a chaque execution.
config_ppm=""
part_bleu="0"
deadline=$(( SECONDS + 300 ))
while (( SECONDS < deadline )); do
  config_ppm="$(capture 1-configuration)" || break
  part_bleu="$(analyse bleu "$config_ppm" | cut -d' ' -f1)"
  sup "$part_bleu" "$SEUIL_BLEU" && break
  sleep 5
done
echo "[front-test] ecran de configuration : $part_bleu de surface bleue (seuil $SEUIL_BLEU)"
[[ -n "$config_ppm" ]] || { echo "[front-test] ECHEC : aucune capture"; exit 1; }
analyse png "$config_ppm" "$OUTDIR/1-configuration.png" >/dev/null

# --- sortie de secours : Ctrl+Alt+F2, puis retour par Ctrl+Alt+F1 -----------
# Teste des le premier ecran : plus tard, la console de secours arriverait
# pendant un effacement — ce qu'elle doit savoir faire, mais pas ce qu'on peut
# observer proprement.
echo "[front-test] bascule vers la console de secours (Ctrl+Alt+F2)"
hmp "sendkey ctrl-alt-f2"
console_ppm=""
part_console="1"
nb_rouge="0"
deadline=$(( SECONDS + 90 ))
while (( SECONDS < deadline )); do
  console_ppm="$(capture 2-console)" || break
  part_console="$(analyse bleu "$console_ppm" | cut -d' ' -f1)"
  nb_rouge="$(analyse rouge "$console_ppm" | cut -d' ' -f1)"
  if sup "$SEUIL_PARTI" "$part_console" && sup "$nb_rouge" "$SEUIL_ROUGE"; then break; fi
  sleep 3
done
[[ -n "$console_ppm" ]] && analyse png "$console_ppm" "$OUTDIR/2-console.png" >/dev/null
echo "[front-test] console de secours : $part_console de bleu, $nb_rouge pixels rouges (invite)"

echo "[front-test] retour au front (Ctrl+Alt+F1)"
hmp "sendkey ctrl-alt-f1"
retour_ppm=""
part_retour="0"
deadline=$(( SECONDS + 90 ))
while (( SECONDS < deadline )); do
  retour_ppm="$(capture 3-retour)" || break
  part_retour="$(analyse bleu "$retour_ppm" | cut -d' ' -f1)"
  sup "$part_retour" "$SEUIL_BLEU" && break
  sleep 3
done
[[ -n "$retour_ppm" ]] && analyse png "$retour_ppm" "$OUTDIR/3-retour.png" >/dev/null
echo "[front-test] retour au front : $part_retour de surface bleue (seuil $SEUIL_BLEU)"

# --- l'ecran de configuration passe la main a la saisie ----------------------
# « Continuer » est le bouton par defaut : une seule touche. L'ecran doit
# CHANGER — s'il ne changeait pas, c'est que le front est reste bloque la.
echo "[front-test] ecran de configuration : « Continuer »"
hmp "sendkey ret"
saisie_ppm=""
part_diff_config="0"
deadline=$(( SECONDS + 120 ))
while (( SECONDS < deadline )); do
  saisie_ppm="$(capture 4-saisie)" || break
  part_diff_config="$(analyse diff "$config_ppm" "$saisie_ppm" | cut -d' ' -f1)"
  sup "$part_diff_config" "$SEUIL_DIFF" && break
  sleep 3
done
[[ -n "$saisie_ppm" ]] && analyse png "$saisie_ppm" "$OUTDIR/4-saisie.png" >/dev/null
echo "[front-test] ecran de saisie : $part_diff_config de pixels modifies (seuil $SEUIL_DIFF)"

echo "[front-test] saisie de l'identifiant $ID_TEST"
taper "$ID_TEST"
sleep 1
frappe_ppm="$(capture 5-frappe)"
analyse png "$frappe_ppm" "$OUTDIR/5-frappe.png" >/dev/null

hmp "sendkey ret"
# Meme raison que plus haut : on attend que l'ecran change au lieu de dormir un
# temps fixe. Sous emulation, dessiner le recapitulatif prend bien plus de
# temps que sur une machine avec KVM.
recap_ppm=""
part_diff="0"
deadline=$(( SECONDS + 120 ))
while (( SECONDS < deadline )); do
  recap_ppm="$(capture 6-recap)" || break
  part_diff="$(analyse diff "$saisie_ppm" "$recap_ppm" | cut -d' ' -f1)"
  sup "$part_diff" "$SEUIL_DIFF" && break
  sleep 5
done
[[ -n "$recap_ppm" ]] && analyse png "$recap_ppm" "$OUTDIR/6-recap.png" >/dev/null
echo "[front-test] recapitulatif : $part_diff de pixels modifies (seuil $SEUIL_DIFF)"

# --- rien ne doit partir sans validation -------------------------------------
# Aucune touche pendant ATTENTE_SANS_TOUCHE secondes : l'ecran doit rester
# bleu, donc le recapitulatif toujours affiche. C'est le controle qui tient la
# promesse de l'image depuis qu'il n'y a plus de decompte — un front qui
# lancerait l'effacement tout seul echoue ici.
echo "[front-test] $ATTENTE_SANS_TOUCHE s sans toucher au clavier : rien ne doit partir"
sleep "$ATTENTE_SANS_TOUCHE"
attente_ppm="$(capture 7-attente)"
part_attente="$(analyse bleu "$attente_ppm" | cut -d' ' -f1)"
analyse png "$attente_ppm" "$OUTDIR/7-attente.png" >/dev/null
echo "[front-test] apres $ATTENTE_SANS_TOUCHE s : $part_attente de surface bleue (doit rester > $SEUIL_BLEU)"

# --- validation formelle ------------------------------------------------------
# Le bouton par defaut est « Annuler » : il faut aller chercher « Effacer
# maintenant » a gauche, puis valider. Deux touches, voulues. Le bleu quitte
# alors l'ecran parce que killbit prend la console.
echo "[front-test] validation : « Effacer maintenant »"
hmp "sendkey left"
sleep 1
hmp "sendkey ret"
parti_ppm=""
part_reste="1"
deadline=$(( SECONDS + 90 ))
while (( SECONDS < deadline )); do
  parti_ppm="$(capture 8-parti)" || break
  part_reste="$(analyse bleu "$parti_ppm" | cut -d' ' -f1)"
  sup "$SEUIL_PARTI" "$part_reste" && break
  sleep 2
done
[[ -n "$parti_ppm" ]] && analyse png "$parti_ppm" "$OUTDIR/8-parti.png" >/dev/null
echo "[front-test] apres validation : $part_reste de surface bleue (seuil < $SEUIL_PARTI)"

# Coupure immediate : killbit vient de demarrer, il n'a aucune raison d'aller
# plus loin.
kill "$qemu_pid" 2>/dev/null || true

echo "[front-test] captures dans $OUTDIR"
rc=0
sup "$part_bleu" "$SEUIL_BLEU" || { echo "[front-test] ECHEC : pas de front dialog a l'ecran"; rc=1; }
sup "$part_diff_config" "$SEUIL_DIFF" || { echo "[front-test] ECHEC : l'ecran de configuration ne passe pas a la saisie"; rc=1; }
sup "$part_diff" "$SEUIL_DIFF" || { echo "[front-test] ECHEC : l'ecran n'a pas reagi a la saisie"; rc=1; }
sup "$part_attente" "$SEUIL_BLEU" || { echo "[front-test] ECHEC : l'effacement est parti SANS validation"; rc=1; }
sup "$SEUIL_PARTI" "$part_reste" || { echo "[front-test] ECHEC : la validation ne lance pas l'effacement"; rc=1; }
sup "$SEUIL_PARTI" "$part_console" || { echo "[front-test] ECHEC : Ctrl+Alt+F2 n'a pas quitte le front"; rc=1; }
sup "$nb_rouge" "$SEUIL_ROUGE" || { echo "[front-test] ECHEC : pas d'invite killbit sur la console de secours"; rc=1; }
sup "$part_retour" "$SEUIL_BLEU" || { echo "[front-test] ECHEC : Ctrl+Alt+F1 ne ramene pas au front"; rc=1; }
(( rc == 0 )) && echo "[front-test] OK : configuration affichee, front reactif, sortie de secours utilisable, rien ne part sans validation"
exit "$rc"
