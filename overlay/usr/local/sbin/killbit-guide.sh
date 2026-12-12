#!/usr/bin/env bash
# Front ncurses (dialog) de l'image « guidee ». L'operateur ne saisit qu'un
# identifiant de poste ; killbit est ensuite lance avec --yes, donc SANS aucune
# demande de confirmation de sa part, et ce front n'en ajoute aucune : un seul
# geste par poste, la saisie de l'identifiant.
#
# Reste un decompte : le recapitulatif (identifiant saisi, serveur, supports qui
# vont y passer) s'affiche DELAI_AVANT_EFFACEMENT secondes puis l'effacement
# part de lui-meme. Echap pendant ce decompte annule. Aucune touche n'est
# attendue : un poste demarre par megarde garde une sortie, le passage normal ne
# coute rien de plus.
#
# Avec --aide-seule, affiche l'ecran d'aide et rend la main (alias « aide »).
set -uo pipefail

RELEASE=/etc/killbit-image-release
LOGDIR=/var/log/killbit
BACKTITLE="killbit  --  Action Numerique Solidaire"
# Secondes d'affichage du recapitulatif avant le depart automatique. Mettre 0
# supprime le decompte : l'effacement part des la validation de l'identifiant.
DELAI_AVANT_EFFACEMENT=8
ACCUEIL_TEXTE=/usr/local/sbin/killbit-session.sh
# Rapport de configuration du poste : memoire (barrettes et emplacements),
# disques (nombre et nature), licence Windows du firmware, etat du Wi-Fi. Son
# resume s'affiche dans le recapitulatif, avant le decompte ; sa version
# complete est ecrite en tete du journal du passage. Le front reste utilisable
# si le fichier manque — une image plus ancienne, par exemple.
INVENTAIRE=/usr/local/sbin/killbit-inventaire.sh
# Remontee d'etat vers le serveur BITS, pour son onglet « Postes ». N'a d'effet
# que sur un poste demarre par le reseau DEPUIS BITS : c'est son menu PXE qui
# ajoute « bits_serveur= » a la ligne du noyau. Partout ailleurs — cle USB,
# autre serveur — le script sort aussitot sans rien envoyer.
#
# Tous les envois sont muets, et tous sauf le dernier partent en arriere-plan :
# un serveur BITS eteint ou lent ne doit ni retarder ni interrompre un
# effacement. Le dernier est attendu (5 s au pire) parce que c'est celui qui
# porte le resultat, et que l'operateur peut eteindre le poste juste apres.
BITS=/usr/local/sbin/killbit-bits.sh
bits() {
  [[ -x "$BITS" ]] || return 0
  "$BITS" "$@" >/dev/null 2>&1 &
}
bits_attendu() {
  [[ -x "$BITS" ]] || return 0
  "$BITS" "$@" >/dev/null 2>&1
}

# Pendant l'effacement, killbit a la console : on ne peut rien lui demander.
# Le seul etat observable est ce qu'il ECRIT, et le journal du passage le
# recoit en direct. On en relit la fin toutes les 20 secondes pour en tirer
# le support en cours et un pourcentage, s'il en affiche un. Rien n'est
# invente : sans pourcentage lisible, le champ est omis, et BITS n'affiche
# alors pas de barre plutot qu'une barre fausse.
bits_suivi() {
  local id="$1" journal="$2" queue dev pct
  while :; do
    sleep 20
    queue="$(tail -c 8192 "$journal" 2>/dev/null | tr -d '\r')"
    dev="$(printf '%s' "$queue" | grep -oE '/dev/[a-z]+[0-9a-z]*' | tail -1)"
    pct="$(printf '%s' "$queue" | grep -oE '[0-9]{1,3}(\.[0-9]+)?[[:space:]]*%' \
      | tail -1 | grep -oE '^[0-9]{1,3}')"
    bits_attendu "$id" "Effacement${dev:+ $dev}" "${pct:-}"
  done
}
# Rappel affiche dans la bordure basse de chaque boite de dialogue. Ctrl+Alt+F2
# bascule sur une console deja connectee en root : c'est la seule sortie qui
# fonctionne aussi pendant que killbit ecrit, puisqu'elle ne passe pas par
# dialog. « guide » y ramene ici.
RAPPEL_SORTIE="Ctrl+Alt+F2 : terminal (revenir : guide)"

report_url="https://actionnumeriquesolidaire.org"
if [[ -r "$RELEASE" ]]; then
  url_lue="$(awk -F= '$1=="report_url"{print $2; exit}' "$RELEASE")"
  [[ -n "$url_lue" ]] && report_url="$url_lue"
fi

# dialog dessine son interface sur la sortie STANDARD et renvoie la saisie sur
# la sortie d'ERREUR. Appele dans une substitution de commande, il dessinerait
# donc dans le tuyau de capture au lieu de l'ecran. Ce wrapper inverse les deux :
# interface sur le terminal, resultat sur la sortie standard, capturable.
# --hline ecrit dans la bordure basse de chaque boite : la sortie de secours
# est donc rappelee sur tous les ecrans, y compris pendant le decompte, et pas
# seulement dans l'aide que personne n'ouvre.
dlg() {
  dialog --backtitle "$BACKTITLE" --hline "$RAPPEL_SORTIE" "$@" \
    3>&1 1>/dev/tty 2>&3 3>&-
}

# Liste des supports, sans ligne d'en-tete dans les deux cas : « ROTA 0/1 » ne
# disait pas a l'operateur s'il avait devant lui un SSD ou des plateaux, le
# script d'inventaire le nomme. Repli sur lsblk si l'image ne le porte pas.
#
# -e 1,2,7,11 ecarte ram, disquette, loop et lecteur optique : sans ce filtre le
# squashfs de l'image live (loop0) et le media de demarrage (sr0) apparaissent
# dans la liste des supports a effacer, juste a cote des vrais disques.
disques() {
  if [[ -x "$INVENTAIRE" ]]; then
    "$INVENTAIRE" --disques
  else
    lsblk -d -e 1,2,7,11 -o NAME,SIZE,ROTA,MODEL,SERIAL 2>/dev/null | tail -n +2
  fi
}

# Les quatre lignes de resume du rapport de configuration, vides si l'image ne
# porte pas le script : le recapitulatif garde alors exactement l'allure qu'il
# avait avant.
configuration_resume() {
  [[ -x "$INVENTAIRE" ]] && "$INVENTAIRE" --resume
}

reseau() {
  local ip
  ip="$(ip -4 -o addr show scope global 2>/dev/null | awk '{print $2": "$4}' | paste -sd' ' -)"
  # killbit contacte son serveur avant d'ecrire, et s'arrete en code 1 s'il
  # ne l'atteint pas : sans reseau, rien n'est efface du tout.
  [[ -n "$ip" ]] || ip="AUCUNE adresse IP -- killbit refusera d'effacer"
  printf '%s' "$ip"
}

# La console physique fait 25 lignes, dont une prise par le backtitle : une
# boite plus haute que 24 ne tient pas a l'ecran. L'aide est donc serree, et
# le reste a l'ecrit (docs/UTILISATION.md).
aide() {
  dlg --title "Aide" --msgbox "\
Cette image efface les disques d'un poste et remonte un rapport.

Deroulement :
  1. saisir l'identifiant (etiquette QRcode : 11 chiffres, ex. 21062200075)
  2. relire le recapitulatif : identifiant, serveur, supports
  3. ne rien faire : l'effacement part seul apres $DELAI_AVANT_EFFACEMENT secondes
     et ne s'arrete plus. Echap pendant le decompte annule.

Un effacement est IRREVERSIBLE, y compris pour un laboratoire.

Sans adresse IP, rien ne sera efface : killbit contacte son
serveur avant d'ecrire. Brancher le cable, ou en Wi-Fi :
  nmcli dev wifi connect <SSID> password <mot_de_passe>

Terminal : Ctrl+Alt+F2, deja connecte en root, meme pendant un
effacement. Retour ici : Ctrl+Alt+F1 ou la commande « guide ».

Configuration (RAM, disques, licence Windows) : « inventaire ».

Serveur : $report_url
Journaux : $LOGDIR" 24 70
}

# Sorties de secours. Une image guidee qui demarre sur rien serait un poste
# inutilisable en atelier : dans les deux cas on retombe sur l'accueil en
# texte, qui ne depend ni de dialog ni d'un terminal de controle.
if [[ "${1:-}" != "--aide-seule" ]]; then
  if ! command -v dialog >/dev/null 2>&1; then
    echo "AVERTISSEMENT : dialog absent de l'image, bascule sur l'accueil texte." >&2
    exec "$ACCUEIL_TEXTE"
  fi
  if ! [[ -c /dev/tty ]]; then
    echo "AVERTISSEMENT : pas de terminal de controle, bascule sur l'accueil texte." >&2
    exec "$ACCUEIL_TEXTE"
  fi
fi

if [[ "${1:-}" == "--aide-seule" ]]; then
  command -v dialog >/dev/null 2>&1 || { "$ACCUEIL_TEXTE" --aide-seule; exit 0; }
  aide
  clear
  exit 0
fi

# Saisie de l'identifiant. Renseigne la variable globale ID ; renvoie 1 si
# l'operateur abandonne (Echap).
ID=""
demander_id() {
  local saisi rc
  while :; do
    saisi="$(dlg --title "Identifiant du poste" \
      --ok-label "Valider" --cancel-label "Aide" \
      --inputbox "\
Saisir l'identifiant du poste, puis valider.

Il figure sur l'etiquette QRcode : 11 chiffres, sans
aucune lettre, par exemple 21062200075.

Reseau  : $(reseau)
Serveur : $report_url" 15 72)"
    rc=$?
    case $rc in
      0) ;;
      1) aide; continue ;;            # bouton Aide
      *) return 1 ;;                  # Echap
    esac

    saisi="${saisi//[[:space:]]/}"
    if [[ -z "$saisi" ]]; then
      dlg --title "Identifiant vide" \
        --msgbox "Aucun identifiant saisi. killbit en exige un." 7 60
      continue
    fi

    # Format canonique : 11 chiffres, aucune lettre. C'est ce format qui est
    # VERIFIE en aval, un identifiant qui s'en ecarte n'y sera pas reconnu.
    # Il n'est pas refuse ici pour autant — killbit accepte aussi les
    # identifiants Killbit.fr, et le front ne doit pas bloquer un atelier sur
    # un cas que personne n'a prevu — mais il est signale, et c'est « Corriger »
    # qui est propose par defaut : une faute de frappe rattache le rapport au
    # mauvais poste, et cela ne se decouvre qu'apres l'effacement.
    if ! [[ "$saisi" =~ ^[0-9]{11}$ ]]; then
      dlg --title "Format inhabituel" --defaultno \
        --yes-label "Utiliser quand meme" --no-label "Corriger" \
        --yesno "\
L'identifiant saisi :

    $saisi

n'est pas au format attendu : 11 chiffres, sans aucune lettre,
par exemple 21062200075. C'est ce format qui est verifie en
aval ; un autre identifiant risque de n'y etre pas reconnu.

L'utiliser quand meme ?" 15 68 || continue
    fi

    ID="$saisi"
    return 0
  done
}

configuration_textbox() {
  local fichier
  if ! [[ -x "$INVENTAIRE" ]]; then
    dlg --title "Configuration" --msgbox \
      "Cette image ne porte pas killbit-inventaire.sh." 7 60
    return
  fi
  fichier="$(mktemp)"
  "$INVENTAIRE" > "$fichier" 2>&1
  dlg --title "Configuration du poste" --exit-label "Fermer" \
    --textbox "$fichier" 24 78
  rm -f "$fichier"
}

effacer() {
  local id="$1" rc horodatage journal suivi
  horodatage="$(date -u '+%Y%m%dT%H%M%SZ')"
  journal="$LOGDIR/$id-$horodatage.log"
  mkdir -p "$LOGDIR"

  # killbit ecrit en texte brut et affiche sa propre progression : on quitte
  # dialog avant de l'appeler plutot que de tenter de l'habiller.
  #
  # « script » (util-linux, deja dans l'image) lui donne un pseudo-terminal, de
  # sorte qu'il se comporte comme sur une console tout en etant journalise. Un
  # simple « | tee » lui presenterait un tuyau a la place d'un terminal.
  clear
  # L'etat du Wi-Fi part avec l'inventaire : c'est la mesure de killbit qui a
  # amene l'atelier a douter de l'image, elle a sa place dans l'historique du
  # poste cote BITS.
  bits "$id" "Inventaire" 5 "Wi-Fi : $([[ -x "$INVENTAIRE" ]] && "$INVENTAIRE" --wifi)"
  # Le rapport de configuration est ecrit EN TETE du journal, avant le premier
  # octet efface : passe l'effacement, la licence Windows du firmware se relit
  # encore (elle est dans une table ACPI) mais les partitions Windows, elles,
  # ont disparu. « script -a » ajoute ensuite la sortie de killbit au meme
  # fichier au lieu de l'ecraser.
  if [[ -x "$INVENTAIRE" ]]; then
    printf 'Lecture de la configuration du poste...\n'
    { printf 'Poste : %s\n\n' "$id"; "$INVENTAIRE"; } > "$journal" 2>&1
  fi
  printf '== killbit -i %s -u %s --yes\n' "$id" "$report_url"
  printf '== journal : %s\n\n' "$journal"
  bits "$id" "Effacement" 10
  bits_suivi "$id" "$journal" >/dev/null 2>&1 &
  suivi=$!
  script -a -q -e -c "killbit -i '$id' -u '$report_url' --yes" "$journal"
  rc=$?
  kill "$suivi" 2>/dev/null
  wait "$suivi" 2>/dev/null
  if [[ "$rc" -eq 0 ]]; then
    bits_attendu "$id" "Termine" 100 "killbit a rendu le code 0" "succès"
  else
    bits_attendu "$id" "Termine" "" "killbit a rendu le code $rc" "échec"
  fi
  printf '\n== killbit a rendu le code %s\n' "$rc"
  printf '== Appuyer sur Entree pour revenir au menu.\n'
  read -r _
  return "$rc"
}

while :; do
  demander_id || { clear; exec "$ACCUEIL_TEXTE"; }

  # La liste ne porte plus de ligne d'en-tete : elle est vide, et non d'une
  # seule ligne, quand aucun disque n'est visible.
  liste="$(disques)"
  if [[ -z "$liste" ]]; then
    dlg --title "Aucun support detecte" --msgbox "\
Aucun disque n'est visible.

Le controleur est peut-etre en mode RAID dans le firmware
du poste : le basculer en AHCI, puis redemarrer." 11 70
    continue
  fi

  # --pause rend 0 quand le decompte arrive au bout, comme sur « Effacer
  # maintenant », et non nul sur Echap et « Annuler » : l'effacement part donc
  # sans intervention, et seul un geste explicite l'empeche.
  if [[ "$DELAI_AVANT_EFFACEMENT" -gt 0 ]]; then
    bits "$ID" "Recapitulatif" 0
    dlg --title "ATTENTION -- effacement irreversible" \
      --ok-label "Effacer maintenant" --cancel-label "Annuler" \
      --pause "\
Poste   : $ID
$(configuration_resume)
Serveur : $report_url
Reseau  : $(reseau)

Supports qui vont etre EFFACES :
$(printf '%s\n' "$liste" | sed 's/^/  /')

Cette operation est IRREVERSIBLE. Echap ou « Annuler » l'arrete
pendant le decompte ; ensuite plus rien ne l'interrompt." 24 74 \
      "$DELAI_AVANT_EFFACEMENT" || { bits "$ID" "Annulé par l'opérateur"; continue; }
  fi

  effacer "$ID" || true

  choix="$(dlg --title "Passage termine" \
    --ok-label "Choisir" --cancel-label "Shell" \
    --menu "Que faire maintenant ?" 14 62 5 \
      suivant "Traiter un autre poste" \
      config  "Revoir la configuration du poste" \
      aide    "Reafficher l'aide" \
      arret   "Eteindre le poste" \
      relance "Redemarrer le poste")" || { clear; exec bash -i; }
  case "$choix" in
    arret)   clear; systemctl poweroff ;;
    relance) clear; systemctl reboot ;;
    aide)    aide ;;
    # Relu APRES l'effacement : la licence du firmware et les barrettes y sont
    # toujours, les partitions Windows n'y sont plus. Le rapport d'avant
    # l'effacement, lui, reste en tete du journal du passage.
    config)  configuration_textbox ;;
    *)       : ;;
  esac
done
