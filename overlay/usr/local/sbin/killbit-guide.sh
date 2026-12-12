#!/usr/bin/env bash
# Front ncurses (dialog) de l'image « guidee ». Trois ecrans par poste :
#
#   1. la CONFIGURATION du poste — modele, memoire, supports, et la LICENCE
#      WINDOWS — affichee avant qu'on ne demande quoi que ce soit, donc avant
#      que le moindre geste puisse detruire quelque chose. C'est la seule
#      occasion de relever la licence d'un poste qu'on reconditionne : passe
#      l'effacement, l'etiquette collee reste la seule source sur un poste
#      d'avant Windows 8 ;
#   2. la saisie de l'identifiant ;
#   3. le recapitulatif, qui ATTEND une validation explicite.
#
# Rien ne part tout seul. Il n'y a pas de decompte, et le bouton par defaut du
# recapitulatif est « Annuler » : une touche frappee par reflexe n'efface rien.
# killbit etant lance avec --yes, il ne posera plus aucune question de son
# cote — cette validation-la est donc la SEULE avant ecriture, et c'est la
# raison pour laquelle elle est formelle et ne s'obtient pas en laissant le
# temps passer.
#
# Avec --aide-seule, affiche l'ecran d'aide et rend la main (alias « aide »).
set -uo pipefail

RELEASE=/etc/killbit-image-release
LOGDIR=/var/log/killbit
BACKTITLE="killbit  --  Action Numerique Solidaire"
ACCUEIL_TEXTE=/usr/local/sbin/killbit-session.sh
# Rapport de configuration du poste : memoire (barrettes et emplacements),
# disques (nombre et nature), licence Windows du firmware, etat du Wi-Fi. Son
# resume s'affiche au premier ecran et dans le recapitulatif ; sa version
# complete est ecrite en tete du journal du passage. Le front reste utilisable
# si le fichier manque — une image plus ancienne, par exemple.
INVENTAIRE=/usr/local/sbin/killbit-inventaire.sh
# L'heure du poste, en une ligne. Elle sert a deux endroits : le resume de
# l'inventaire, qui la porte deja, et le message d'echec de killbit — une
# horloge dans le passe est la seule cause d'echec qui ne se voie nulle part
# ailleurs. Voir killbit-horloge.sh.
HORLOGE=/usr/local/sbin/killbit-horloge.sh
horloge() {
  if [[ -x "$HORLOGE" ]]; then
    "$HORLOGE" --resume
  else
    date -u '+%Y-%m-%d %H:%M UTC'
  fi
}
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
# est donc rappelee sur tous les ecrans, le recapitulatif compris, et pas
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
  1. lire la configuration affichee : memoire, supports, et la
     LICENCE WINDOWS du poste, a relever maintenant
  2. saisir l'identifiant (etiquette QRcode : 11 chiffres)
  3. choisir « Effacer maintenant » sur le recapitulatif.
     Rien ne part tout seul : sans ce choix, rien n'est efface.

Un effacement est IRREVERSIBLE, y compris pour un laboratoire.

Sans adresse IP, rien ne sera efface : killbit contacte son
serveur avant d'ecrire. Brancher le cable, ou en Wi-Fi :
  nmcli dev wifi connect <SSID> password <mot_de_passe>

Terminal : Ctrl+Alt+F2, deja connecte en root, meme pendant un
effacement. Retour ici : Ctrl+Alt+F1 ou « guide ». Rapport de
configuration complet en console : « inventaire ».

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

# Premier ecran de chaque passage : ce qu'il y a DANS le poste, avant qu'on
# demande quoi que ce soit. La licence Windows y figure en clair et sur ses
# propres lignes — c'est le seul moment ou elle sera relevee, et sur un poste
# d'avant Windows 8 il n'y a pas de seconde chance : la cle n'est que sur
# l'etiquette collee, qui part avec la coque.
#
# « Detail » ouvre le rapport complet (memoire emplacement par emplacement,
# partitions Windows trouvees, journal du noyau pour le Wi-Fi). « Quitter » et
# Echap rendent la main en ligne de commande, comme sur l'ecran de saisie.
#
# Rend 1 si l'operateur quitte ; l'image sans le script d'inventaire saute cet
# ecran plutot que d'en afficher un vide.
configuration_ecran() {
  local liste="$1" resume rc supports texte hauteur
  [[ -x "$INVENTAIRE" ]] || return 0
  printf 'Lecture de la configuration du poste...\n'
  resume="$("$INVENTAIRE" --resume | grep -v '^Windows')"
  if [[ -n "$liste" ]]; then
    supports="$(printf '%s\n' "$liste" | sed 's/^/  /')"
  else
    supports="  AUCUN disque visible -- controleur en mode RAID dans le
  firmware du poste ? Le basculer en AHCI, puis redemarrer."
  fi
  # La licence est pliee a 64 colonnes : la cle, qui ne contient aucun espace,
  # se retrouve alors seule sur sa ligne, lisible d'un coup d'oeil par qui doit
  # la recopier.
  texte="\
A relever MAINTENANT : apres l'effacement il sera trop tard.

$resume

Licence Windows :
$("$INVENTAIRE" --licence | fold -w 64 -s | sed 's/^/  /')

Supports detectes :
$supports"
  # Boite ajustee au contenu : 2 bordures, 2 marges, la ligne des boutons et
  # son separateur. Plafonnee a 24, hauteur utile de la console physique une
  # fois le bandeau du haut pris.
  hauteur=$(( $(printf '%s\n' "$texte" | wc -l) + 7 ))
  [[ "$hauteur" -gt 24 ]] && hauteur=24
  while :; do
    # --yesno et non --msgbox : msgbox n'affiche qu'un bouton, la sortie
    # existerait sans que personne ne la voie.
    dlg --title "Configuration du poste" \
      --yes-label "Continuer" --no-label "Quitter" \
      --extra-button --extra-label "Detail" \
      --yesno "$texte" "$hauteur" 74
    rc=$?
    case $rc in
      0) return 0 ;;                 # « Continuer »
      3) configuration_textbox ;;    # « Detail », puis on revient ici
      *) return 1 ;;                 # « Quitter » ou Echap
    esac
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
    # Le verdict d'horloge part avec l'échec : vu de BITS, c'est la difference
    # entre « code 1 » et « code 1, et voila pourquoi ». Le champ est tronque a
    # 200 caracteres par killbit-bits.sh, les deux tiennent largement.
    bits_attendu "$id" "Termine" "" "killbit a rendu le code $rc -- horloge : $(horloge)" "échec"
  fi
  printf '\n== killbit a rendu le code %s\n' "$rc"
  # Un echec de killbit est muet sur sa cause une fois l'ecran defile. Les deux
  # causes vues a l'atelier sont affichees ici, la premiere parce qu'elle est
  # invisible autrement : une horloge dans le passe fait echouer la verification
  # du certificat du serveur, killbit rend « SSL certificate or SSH remote key
  # was not ok » (libcurl 60) et sort en code 1 sans rien ecrire.
  if [[ "$rc" -ne 0 ]]; then
    printf '== Aucun disque n a ete efface. Deux causes a verifier :\n'
    printf '==  1. l heure du poste -- %s\n' "$(horloge)"
    printf '==     si elle est fausse : date -s "AAAA-MM-JJ HH:MM" puis recommencer\n'
    printf '==  2. le reseau ou le serveur -- %s\n' "$report_url"
  fi
  printf '== Appuyer sur Entree pour revenir au menu.\n'
  read -r _
  return "$rc"
}

while :; do
  # La liste ne porte plus de ligne d'en-tete : elle est vide, et non d'une
  # seule ligne, quand aucun disque n'est visible. Elle est lue une fois ici,
  # et sert aux deux ecrans qui suivent.
  liste="$(disques)"

  configuration_ecran "$liste" || { clear; exec "$ACCUEIL_TEXTE"; }
  demander_id || { clear; exec "$ACCUEIL_TEXTE"; }

  if [[ -z "$liste" ]]; then
    dlg --title "Aucun support detecte" --msgbox "\
Aucun disque n'est visible.

Le controleur est peut-etre en mode RAID dans le firmware
du poste : le basculer en AHCI, puis redemarrer." 11 70
    continue
  fi

  # Validation EXPLICITE, et rien d'autre : pas de decompte, aucun depart
  # automatique. --defaultno met le curseur sur « Annuler », de sorte qu'une
  # touche frappee par reflexe, ou un poste demarre par megarde sur lequel
  # quelqu'un appuie sur Entree, n'efface rien. killbit etant lance avec --yes,
  # c'est la seule confirmation avant ecriture de cette image.
  bits "$ID" "Recapitulatif" 0
  dlg --title "ATTENTION -- effacement irreversible" \
    --defaultno --yes-label "Effacer maintenant" --no-label "Annuler" \
    --yesno "\
Poste   : $ID
$(configuration_resume)
Serveur : $report_url
Reseau  : $(reseau)

Supports qui vont etre EFFACES :
$(printf '%s\n' "$liste" | sed 's/^/  /')

Cette operation est IRREVERSIBLE et ne s'interrompt plus une fois
lancee. Rien ne part tant que « Effacer maintenant » n'a pas ete
choisi." 24 74 || { bits "$ID" "Annulé par l'opérateur"; continue; }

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
