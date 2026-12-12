#!/usr/bin/env bash
# Rapport de configuration du poste, lu AVANT l'effacement.
#
# killbit remonte bien un inventaire a son serveur — il appelle
# « inxi -G -s -N -A -C -M -m -I --output json » — mais c'est le binaire qui le
# compose : on ne peut rien y ajouter. Trois choses manquaient donc a
# l'atelier, et les trois ne se lisent que sur un poste encore intact :
#   - combien de barrettes, de quel type, et combien d'emplacements libres ;
#   - combien de disques et de quelle nature (NVMe, SSD SATA, plateaux), pas
#     seulement une taille ;
#   - la licence Windows, qui depuis Windows 8 est DANS LE FIRMWARE (table ACPI
#     MSDM) : elle survit a l'effacement et se relit sur le poste reinstalle,
#     alors que celle d'un poste plus ancien n'existe que sur l'etiquette
#     collee, qui s'efface ou se decolle.
#
# Ce rapport est ecrit en tete du journal de chaque passage, et son resume
# s'affiche sur le PREMIER ecran du front, avant meme la saisie de
# l'identifiant — donc avant qu'il ne soit trop tard pour noter quoi que ce
# soit.
#
# Usage :
#   killbit-inventaire.sh              rapport complet
#   killbit-inventaire.sh --resume     les quelques lignes du recapitulatif
#   killbit-inventaire.sh --disques    la liste des supports, lisible
#   killbit-inventaire.sh --licence    la licence Windows seule
#   killbit-inventaire.sh --wifi       l'etat du Wi-Fi en une ligne
#   killbit-inventaire.sh --horloge    l'heure du poste et son verdict
#
# Aucune ecriture, aucun effacement : ce script ne fait que lire.
set -uo pipefail

# Les deux tables ACPI qui portent la licence Windows. Les variables permettent
# de pointer ailleurs que sur le vrai firmware : c'est ce dont se sert
# tests/licence-windows-test.sh, qui fabrique des tables de synthese.
MSDM="${KILLBIT_MSDM:-/sys/firmware/acpi/tables/MSDM}"
SLIC="${KILLBIT_SLIC:-/sys/firmware/acpi/tables/SLIC}"

# L'heure du poste. Elle a sa place ici parce qu'elle decide du sort du passage
# sans rien afficher d'elle-meme : une horloge dans le passe fait echouer la
# verification du certificat du serveur, killbit sort en code 1, et aucun disque
# n'est efface. Voir killbit-horloge.sh.
HORLOGE="${KILLBIT_HORLOGE:-/usr/local/sbin/killbit-horloge.sh}"

# dmidecode -s rend parfois les valeurs de remplissage laissees par le
# fabricant de la carte. Elles n'apprennent rien et encombrent l'ecran.
dmi() {
  local v
  v="$(dmidecode -s "$1" 2>/dev/null | grep -v '^#' | head -1)"
  v="${v#"${v%%[![:space:]]*}"}"
  v="${v%"${v##*[![:space:]]}"}"
  case "$v" in
    ''|"To Be Filled By O.E.M."|"To be filled by O.E.M."|"System Product Name"|\
    "Default string"|"Not Specified"|"Not Available"|"None"|"Unknown"|\
    "O.E.M."|"INVALID"|"Chassis Manufacture"|"Default String") printf '' ;;
    *) printf '%s' "$v" ;;
  esac
}

poste_modele() {
  local fab mod sn
  fab="$(dmi system-manufacturer)"; mod="$(dmi system-product-name)"
  sn="$(dmi system-serial-number)"
  [[ -z "$fab$mod" ]] && { printf 'modele illisible (DMI muet)'; return; }
  printf '%s' "${fab:+$fab }$mod"
  [[ -n "$sn" ]] && printf '  (s/n %s)' "$sn"
}

# --- memoire ------------------------------------------------------------------
# Les tailles SMBIOS sont binaires : le « GB » de dmidecode vaut 1024 Mio, d'ou
# la conversion ci-dessous et l'affichage en Gio. Un emplacement vide porte
# « Size: No Module Installed » : c'est ce qui donne le nombre d'emplacements
# libres, l'information que l'atelier cherche quand il veut ajouter une
# barrette.
memoire_brute() {
  dmidecode -t 17 2>/dev/null | awk '
    /^Memory Device$/ { n++; loc[n]=""; sz[n]=0; ty[n]=""; ff[n]=""; sp[n]=""; man[n]=""; pn[n]=""; next }
    n > 0 && /: / {
      sub(/^[[:space:]]+/, "")
      k = substr($0, 1, index($0, ": ") - 1)
      v = substr($0, index($0, ": ") + 2)
      sub(/[[:space:]]+$/, "", v)
      if (k == "Size" && v ~ /^[0-9]+ (kB|MB|GB|TB)$/) {
        split(v, a, " ")
        m = a[1] + 0
        if (a[2] == "kB") m = m / 1024
        if (a[2] == "GB") m = m * 1024
        if (a[2] == "TB") m = m * 1048576
        sz[n] = m
      }
      else if (k == "Locator")                 loc[n] = v
      else if (k == "Type")                    ty[n]  = v
      else if (k == "Form Factor")             ff[n]  = v
      else if (k == "Configured Memory Speed") sp[n]  = v
      else if (k == "Speed" && sp[n] == "")    sp[n]  = v
      else if (k == "Manufacturer")            man[n] = v
      else if (k == "Part Number")             pn[n]  = v
    }
    END {
      total = 0; occupes = 0
      for (i = 1; i <= n; i++) {
        if (sz[i] > 0) { total += sz[i]; occupes++ }
        printf "D\t%s\t%d\t%s\t%s\t%s\t%s\t%s\n", loc[i], sz[i], ty[i], ff[i], sp[i], man[i], pn[i]
      }
      printf "T\t%d\t%d\t%d\n", n, occupes, total
    }
  '
}

memoire_resume() {
  local brut
  brut="$(memoire_brute)"
  [[ -z "$brut" ]] && { printf 'illisible (DMI muet)'; return; }
  printf '%s\n' "$brut" | awk -F'\t' '
    $1 == "D" && $3 > 0 {
      occ++
      # Un parc de reemploi melange les barrettes : on ne resume le type que
      # s il est le meme partout, sinon le detail est dans le rapport complet.
      ty = ($4 == "Unknown") ? "" : $4
      ff = ($5 == "Unknown") ? "" : $5
      sp = ($6 == "Unknown") ? "" : $6
      sig = ty " " ff " " sp
      if (signature == "") signature = sig
      else if (signature != sig) melange = 1
    }
    $1 == "T" { emplacements = $2; total = $4 }
    END {
      if (emplacements == 0) { print "illisible (aucun emplacement declare)"; exit }
      gio = total / 1024
      if (gio == int(gio)) printf "%d Gio", gio; else printf "%.1f Gio", gio
      printf " -- %d barrette%s sur %d", occ, (occ > 1 ? "s" : ""), emplacements
      if (melange) printf "  (types melanges, voir le journal)"
      else if (signature != "  ") { gsub(/  +/, " ", signature); sub(/^ +/, "", signature); sub(/ +$/, "", signature); if (signature != "") printf "  (%s)", signature }
      print ""
    }
  '
}

memoire_detail() {
  memoire_brute | awk -F'\t' '
    $1 == "D" {
      if ($3 > 0) {
        gio = $3 / 1024
        if (gio == int(gio)) taille = sprintf("%d Gio", gio); else taille = sprintf("%.1f Gio", gio)
      } else taille = "VIDE"
      ty = ($4 == "" || $4 == "Unknown") ? "-" : $4
      ff = ($5 == "" || $5 == "Unknown") ? "-" : $5
      sp = ($6 == "" || $6 == "Unknown") ? "-" : $6
      ligne = sprintf("  %-18s %-9s %-8s %-9s %-11s %s %s", $2, taille, ty, ff, sp, $7, $8)
      sub(/[[:space:]]+$/, "", ligne)
      print ligne
    }
    $1 == "T" {
      gio = $4 / 1024
      printf "  ---\n  total %s Gio sur %d emplacement(s), %d occupe(s), %d libre(s)\n", \
        (gio == int(gio) ? sprintf("%d", gio) : sprintf("%.1f", gio)), $2, $3, $2 - $3
    }
  '
}

# --- disques ------------------------------------------------------------------
# -e 1,2,7,11 ecarte ram, disquette, loop et lecteur optique : sans ce filtre le
# squashfs de l'image live (loop0) et le media de demarrage (sr0) apparaissent
# parmi les supports a effacer.
champ() {
  lsblk -d -n -o "$2" "/dev/$1" 2>/dev/null \
    | sed 's/^[[:space:]]*//; s/[[:space:]]*$//' | head -1
}

nature() {
  local tran="$1" rota="$2" nat
  case "$tran" in
    nvme) printf 'NVMe SSD'; return ;;
    mmc)  printf 'eMMC'; return ;;
  esac
  if [[ "$rota" == "1" ]]; then nat="HDD"; else nat="SSD"; fi
  [[ -n "$tran" ]] && nat="$nat ${tran^^}"
  printf '%s' "$nat"
}

disques_liste() {
  local nom taille rota tran modele serie
  for nom in $(lsblk -d -n -e 1,2,7,11 -o NAME 2>/dev/null); do
    taille="$(champ "$nom" SIZE)"; rota="$(champ "$nom" ROTA)"
    tran="$(champ "$nom" TRAN)";  modele="$(champ "$nom" MODEL)"
    serie="$(champ "$nom" SERIAL)"
    printf '%-9s %-8s %-9s %-24.24s %s\n' \
      "$nom" "$taille" "$(nature "$tran" "$rota")" "${modele:-modele inconnu}" "$serie"
  done
}

disques_nombre() { lsblk -d -n -e 1,2,7,11 -o NAME 2>/dev/null | grep -c .; }

# --- Wi-Fi --------------------------------------------------------------------
# Ce que killbit mesure, a l'identique : run_laptop_and_wifi_check capture la
# sortie de « nmcli dev wifi list » et conclut « wifi non operationnel » quand
# elle est VIDE. Or elle ne l'est que s'il n'existe AUCUNE interface sans fil :
# des qu'une carte est la, nmcli imprime son en-tete de colonnes (126 octets),
# radio eteinte, carte non geree ou bloquee par rfkill — mesure faite en VM.
# D'ou le resume ci-dessous : il dit ce que killbit va conclure, avant qu'il ne
# le conclue, et pourquoi.
#
# --rescan no : l'en-tete ne depend pas du balayage, le verdict est donc le
# meme, mais le recapitulatif reste immediat au lieu d'attendre un scan.
wifi_verdict() {
  if [[ -z "$(nmcli dev wifi list --rescan no 2>/dev/null)" ]]; then
    printf 'NON OPERATIONNEL'
  else
    printf 'fonctionne'
  fi
}

wifi_cartes() {
  local lien nom pilote
  for lien in /sys/class/net/*/wireless; do
    [[ -e "$lien" ]] || continue
    nom="$(basename "$(dirname "$lien")")"
    pilote="$(basename "$(readlink -f "$(dirname "$lien")/device/driver" 2>/dev/null)" 2>/dev/null)"
    [[ "$pilote" == "/" || -z "$pilote" ]] && pilote="pilote inconnu"
    printf '%s (%s)\n' "$nom" "$pilote"
  done
}

wifi_blocages() {
  # rfkill est dans l'image depuis la v0.4.0 ; le repli sur sysfs garde ce
  # script utilisable sur une image plus ancienne ou sur un autre systeme.
  if command -v rfkill >/dev/null 2>&1; then
    rfkill list 2>/dev/null | sed 's/^/  /'
    return
  fi
  local r
  for r in /sys/class/rfkill/*; do
    [[ -e "$r/name" ]] || continue
    printf '  %s  type=%s  soft=%s  hard=%s\n' \
      "$(cat "$r/name")" "$(cat "$r/type")" "$(cat "$r/soft")" "$(cat "$r/hard")"
  done
}

# Le verdict en premier, la liste des cartes ensuite : la ligne est tronquee a
# 70 colonnes dans le recapitulatif, et c'est le verdict qui doit survivre a la
# troncature, pas le nom des interfaces.
wifi_resume() {
  local cartes nb
  cartes="$(wifi_cartes)"
  nb="$(printf '%s' "$cartes" | grep -c . )"
  if [[ "$nb" -eq 0 ]]; then
    printf 'killbit verra : NON OPERATIONNEL -- aucune carte sans fil'
    return
  fi
  printf 'killbit verra : %s -- %s carte%s %s' \
    "$(wifi_verdict)" "$nb" "$([[ "$nb" -gt 1 ]] && echo s)" \
    "$(printf '%s' "$cartes" | paste -sd' ' -)"
}

# --- licence Windows ----------------------------------------------------------
# MSDM (Microsoft Data Management) : table ACPI posee par le fabricant depuis
# Windows 8. Structure verifiee octet par octet sur une machine Dell :
#   36 octets d'en-tete ACPI standard, puis une structure SLS dont le champ de
#   longueur est a l'offset 52 et vaut 29 — les 29 derniers octets du fichier
#   sont la cle, en ASCII, sans fin de ligne, au format XXXXX-XXXXX-XXXXX-XXXXX-XXXXX.
# On lit la longueur declaree plutot que de supposer 29.
#
# SLIC : marqueur OEM de l'epoque Vista/7. Il atteste que le poste a ete vendu
# avec Windows mais ne contient PAS de cle : celle-la est sur l'etiquette collee
# au poste, et il faut la relever avant de le reconditionner.
#
# Le fichier est en 0400 : ce script doit tourner en root, ce qui est le cas
# partout dans cette image.
# Avec « court », rend une forme qui tient dans la largeur d'une boite dialog
# (70 colonnes utiles) : c'est la forme affichee dans le recapitulatif.
licence_windows() {
  local mode="${1:-long}" longueur cle
  if [[ -r "$MSDM" ]]; then
    longueur="$(od -An -tu4 -j52 -N4 "$MSDM" 2>/dev/null | tr -d ' \n')"
    [[ "$longueur" =~ ^[0-9]+$ ]] && [[ "$longueur" -gt 0 ]] && [[ "$longueur" -le 64 ]] || longueur=29
    cle="$(tail -c "$longueur" "$MSDM" 2>/dev/null | tr -d '\0\r\n')"
    if [[ "$cle" =~ ^[A-Z0-9]{5}(-[A-Z0-9]{5}){4}$ ]]; then
      if [[ "$mode" == "court" ]]; then
        printf 'OEM (MSDM) : %s' "$cle"
      else
        printf 'licence OEM dans le firmware (MSDM) : %s' "$cle"
      fi
      return
    fi
    printf 'table MSDM presente mais illisible (%s octets declares)' "$longueur"
    return
  fi
  if [[ -e "$MSDM" ]]; then
    printf 'table MSDM presente, non lisible -- relancer en root'
    return
  fi
  if [[ -e "$SLIC" ]]; then
    if [[ "$mode" == "court" ]]; then
      printf 'SLIC sans cle -- RELEVER L_ETIQUETTE DU POSTE'
    else
      printf 'marqueur OEM SLIC (Windows 7 ou anterieur), sans cle -- la cle est sur l_etiquette collee au poste, la relever avant de reconditionner'
    fi
    return
  fi
  printf 'aucune licence dans le firmware (ni MSDM ni SLIC)'
}

# Un poste peut porter une licence firmware sans Windows installe, et
# l'inverse. Les deux reponses interessent l'atelier, on les donne separement.
windows_sur_disque() {
  lsblk -n -o KNAME,FSTYPE,SIZE,LABEL 2>/dev/null \
    | awk '$2 == "ntfs" || $2 == "BitLocker" { printf "    %s  %s  %s  %s\n", $1, $2, $3, $4 }'
}

# --- sorties ------------------------------------------------------------------
# Chaque ligne est tronquee a 70 colonnes : c'est la largeur utile d'une boite
# dialog de 74, et un modele a rallonge ne doit pas faire deborder — ni couper —
# le recapitulatif qui s'affiche juste avant l'effacement. La ligne de licence
# fait 51 colonnes au plus, la cle n'est donc jamais rognee.
# Repli sur « date » quand l'image ne porte pas le script d'horloge : la ligne
# reste affichee, sans verdict.
horloge_resume() {
  if [[ -x "$HORLOGE" ]]; then
    "$HORLOGE" --resume
  else
    date -u '+%Y-%m-%d %H:%M UTC'
  fi
}

resume() {
  {
    printf 'Modele  : %s\n' "$(poste_modele)"
    printf 'Memoire : %s\n' "$(memoire_resume)"
    printf 'Windows : %s\n' "$(licence_windows court)"
    printf 'Wi-Fi   : %s\n' "$(wifi_resume)"
    printf 'Horloge : %s\n' "$(horloge_resume)"
  } | cut -c1-70
}

complet() {
  local ntfs
  printf '================================================================\n'
  printf ' RAPPORT DE CONFIGURATION  --  %s\n' "$(date -u '+%Y-%m-%d %H:%M:%SZ')"
  printf '================================================================\n\n'
  printf 'Poste\n'
  printf '  modele     : %s\n' "$(poste_modele)"
  printf '  chassis    : %s\n' "$(dmi chassis-type)"
  printf '  BIOS       : %s %s  (%s)\n' "$(dmi bios-vendor)" "$(dmi bios-version)" "$(dmi bios-release-date)"
  printf '  carte mere : %s %s\n' "$(dmi baseboard-manufacturer)" "$(dmi baseboard-product-name)"
  printf '  processeur : %s\n' "$(dmi processor-version)"
  printf '\nMemoire\n'
  memoire_detail
  printf '\nDisques (%s)\n' "$(disques_nombre)"
  disques_liste | sed 's/^/  /'
  printf '\nLicence Windows\n'
  printf '  firmware   : %s\n' "$(licence_windows)"
  # Offsets de l'en-tete ACPI : OEMID sur 6 octets a l'offset 10, OEM Table ID
  # sur 8 a l'offset 16. Au-dela c'est du binaire (OEM Revision), d'ou le
  # filtre sur les caracteres imprimables.
  [[ -r "$MSDM" ]] && printf '  table MSDM : OEM %s\n' \
    "$(dd if="$MSDM" bs=1 skip=10 count=14 status=none 2>/dev/null | tr -cd '[:print:]' | sed 's/[[:space:]]\+/ /g; s/ *$//')"
  [[ -e "$SLIC" ]] && printf '  table SLIC : presente (marqueur OEM Windows 7 ou anterieur)\n'
  ntfs="$(windows_sur_disque)"
  if [[ -n "$ntfs" ]]; then
    printf '  sur disque : partitions Windows trouvees\n%s\n' "$ntfs"
  else
    printf '  sur disque : aucune partition NTFS visible\n'
  fi
  printf '\nWi-Fi\n'
  printf '  resume     : %s\n' "$(wifi_resume)"
  printf '  controleurs reseau vus par le bus PCI :\n'
  lspci -nnk 2>/dev/null | grep -A3 -iE 'network controller|ethernet controller' | sed 's/^/    /'
  printf '  rfkill :\n'
  wifi_blocages
  printf '  nmcli dev :\n'
  nmcli -t -f DEVICE,TYPE,STATE,CONNECTION dev 2>/dev/null | sed 's/^/    /'
  printf '  nmcli radio :\n'
  nmcli radio 2>/dev/null | sed 's/^/    /'
  printf '  nmcli dev wifi list : %s octets -> killbit remontera : %s\n' \
    "$(nmcli dev wifi list --rescan no 2>/dev/null | wc -c)" "$(wifi_verdict)"
  if command -v iw >/dev/null 2>&1; then
    printf '  iw dev :\n'
    iw dev 2>/dev/null | sed 's/^/    /'
  fi
  printf '  journal du noyau (pilotes sans fil et micrologiciels) :\n'
  dmesg 2>/dev/null | grep -iE 'iwlwifi|ath[0-9]+k|ath9k|brcm|rtw|mt7|cfg80211|rfkill|firmware' \
    | tail -15 | sed 's/^/    /'
  printf '\nHorloge\n'
  if [[ -x "$HORLOGE" ]]; then
    "$HORLOGE" --complet
  else
    printf '  heure systeme : %s UTC  (image sans killbit-horloge.sh)\n' "$(date -u '+%Y-%m-%d %H:%M')"
  fi
  printf '\nReseau\n'
  ip -4 -o addr show scope global 2>/dev/null | awk '{printf "  %s : %s\n", $2, $4}'
  ip -6 -o addr show scope global 2>/dev/null | awk '{printf "  %s : %s\n", $2, $4}'
  printf '================================================================\n'
}

case "${1:-}" in
  --resume)  resume ;;
  --disques) disques_liste ;;
  --licence) licence_windows; printf '\n' ;;
  --wifi)    wifi_resume; printf '\n' ;;
  --horloge) horloge_resume; printf '\n' ;;
  ''|--complet) complet ;;
  *) printf 'Usage : %s [--complet|--resume|--disques|--licence|--wifi|--horloge]\n' "${0##*/}" >&2; exit 2 ;;
esac
