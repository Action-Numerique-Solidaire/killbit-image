# Comment l'ISO est construite

Document destiné à qui doit modifier, déboguer ou reprendre la chaîne de
construction.

---

## 1. Vue d'ensemble

Tout tient dans un seul script, [`build-iso.sh`](../build-iso.sh), appelé soit
à la main, soit par GitHub Actions. Il n'utilise **pas** `live-build` : l'outil
a été écarté après une série de blocages sur les archives actuelles, au profit
d'un enchaînement direct et lisible.

```
killbit (binaire distant)
        │  telechargement + verification SHA-256
        ▼
debootstrap trixie  ──►  chroot minimal
        │
        │  apt : bibliotheques, outils disque, confort console
        │  overlay : accueil operateur, historique pre-rempli, reseau, marqueur
        │  grub-mkstandalone : chargeur UEFI (dans le chroot)
        │  purge des paquets de fabrication + doc/man/locales
        ▼
    mksquashfs  ──►  filesystem.squashfs
        │
        │  + noyau + initrd + isolinux + menu GRUB
        ▼
      xorriso  ──►  killbit-live.iso  (hybride BIOS + UEFI, dd-able)
```

---

## 2. Les étapes, dans l'ordre

| # | Étape | Pourquoi |
|---|---|---|
| 1 | Télécharger killbit et vérifier son empreinte | Inutile de construire 500 Mo si le binaire n'est pas celui attendu. L'échec est immédiat. |
| 2 | `debootstrap --variant=minbase trixie` | Base Debian minimale. Réutilisée si le chroot existe déjà, ce qui ramène un rebuild à une centaine de secondes — et à une cinquantaine avec `KILLBIT_RAPIDE=1`. |
| 3 | `apt-get install --no-install-recommends` | Garde l'image légère. Impose en contrepartie de lister explicitement ce que les recommandations auraient apporté. |
| 4 | Geler `update_initramfs` | `initramfs-tools` est installé seul, puis sa configuration passe à `no`. Sans cela l'initramfs est régénéré **quatre fois** par construction, alors qu'une seule compte. Voir plus bas. |
| 5 | Installer killbit et l'overlay | Le binaire va dans `/usr/local/bin`, l'empreinte dans `/etc/killbit-image-release`. |
| 6 | `grub-mkstandalone` **dans le chroot** | Produit `BOOTX64.EFI` puis une image FAT `efi.img`. Fait dans le chroot, l'hôte n'a donc besoin ni de `grub-efi-amd64-bin` ni de `mtools`. |
| 6bis | Extraire `isolinux.bin`, `isohdpfx.bin` et les `*.c32` | Les sortir du chroot **maintenant** est ce qui permet de purger juste après les paquets qui les fournissent. Lus plus tard, ils auraient imposé de garder 37 Mo d'outils de fabrication dans l'image livrée. |
| 6ter | Purge des paquets de fabrication, de la doc, des pages de manuel et des locales non françaises | Une image d'effacement hors ligne n'a pas besoin de `mtools` ni de pages de manuel. |
| 6quater | `update-initramfs -c -k all`, **la dernière et la seule qui compte** | Le contenu du chroot est définitif : live-boot est là, les outils de fabrication sont partis. Le réglage par défaut est rétabli avant, pour ne pas livrer une image où `update-initramfs` serait silencieusement désactivé. |
| 7 | `mksquashfs` | `zstd` niveau **18**, **blocs de 1 Mo**. zstd décompresse plusieurs fois plus vite que `xz`, ce qui raccourcit autant le démarrage chez l'opérateur que les tests d'amorçage ; le noyau Debian 13 déclare `CONFIG_SQUASHFS_ZSTD=y`. Le bloc compte beaucoup, le niveau aussi mais pas où on croyait : voir les deux tableaux de mesures plus bas. |
| 8 | Menus isolinux et GRUB | Un menu par mode d'amorçage. |
| 9 | `xorriso` | Assemble l'ISO avec **deux entrées El Torito**. |

---

## 2bis. Ce que chaque phase coûte

Construction à froid, mesurée sur un portable avec KVM (`KILLBIT_ISO_WORK` vidé
au préalable) :

| Phase | Durée |
|---|---|
| Téléchargement et vérification de killbit | 2 s |
| `debootstrap` trixie | 35 s |
| `apt-get update` + `upgrade` | 4 s |
| `apt-get install` (50 paquets demandés, 225 installés) | 87 s |
| Paquets vides pour les dépendances de compilation | < 1 s |
| `update-initramfs` | 11 s |
| Purge des paquets de fabrication | 14 s |
| `mksquashfs` (zstd 22, blocs de 1 Mio) | 57 s |
| `xorriso` | 2 s |
| **Total** | **212 s** |

### Ce qui a été repris sur le temps de construction

Trois mesures ont suffi à savoir où regarder. Sur la CI, qui part d'un chroot
neuf à chaque fois, la construction de l'ISO prenait **141 s** ; en local, sur
un chroot réutilisé, **155 s**.

**L'initramfs était régénéré quatre fois.** Compté dans le journal de la CI :
deux fois pendant l'installation des paquets (`linux-image`, puis `live-boot`),
une fois explicitement, une dernière fois par les déclencheurs `dpkg` de la
purge des paquets de fabrication. Seule la dernière finit dans l'image ; les
trois autres sont du travail jeté, 8 à 15 s chacune. `initramfs-tools` est
désormais installé seul d'abord — sans noyau, son installation ne déclenche
rien —, sa configuration passe à `update_initramfs=no` pendant toute la phase
apt, et la génération se fait à la fin, quand le contenu du chroot est
définitif. Le réglage est rétabli juste avant, pour ne pas livrer une image où
une mise à jour de noyau échouerait en silence.

Il en reste **deux** sur une construction à froid, pas une :
`update_initramfs=no` exempte explicitement l'installation d'un noyau, et le
`postinst` de `linux-image` en génère donc une au passage. Sur un chroot
réutilisé, où le noyau est déjà là, il n'en reste bien qu'une. Mesuré : quatre
avant, deux en CI et une en local après.

**Le niveau 22 du squashfs ne rendait rien.** Même chroot, blocs de 1 Mio,
8 cœurs, même contenu à chaque fois :

| Niveau zstd | Taille | Durée |
|---|---|---|
| 22 | 279 121 920 o | 75 s |
| 19 | 279 126 016 o | 63 s |
| **18** *(retenu)* | **279 433 216 o** | **52 s** |
| 17 | 285 491 200 o | 36 s |
| 16 | 291 102 720 o | 33 s |
| 15 | 295 690 240 o | 20 s |
| 12 | 296 460 288 o | 14 s |
| 9 | 296 968 192 o | 9 s |

Entre 18 et 22 : **0,3 Mo**, pour 23 secondes — un tiers de l'étape la plus
longue de la construction. En dessous de 18, on paie en mégaoctets pour de
bon : 6 Mo pour passer à 17, 15 Mo pour passer à 15. Le 18 est donc le dernier
niveau gratuit, et c'est celui retenu. `KILLBIT_SQUASHFS_LEVEL=15` reste là
pour une image d'essai qu'on ne publie pas.

**Résultat mesuré**, les trois corrections ensemble :

| | avant | après |
|---|---|---|
| Construction locale, chroot réutilisé | 155 s | **98 s** |
| Construction de l'ISO sur la CI (chroot neuf) | 141 s | **72 s** |
| Étapes de test sur la CI | 222 s | **102 s** |
| **Job `build` de la CI, bout en bout** | **6 min 47 s** | **3 min 31 s** |

L'ISO passe de 323 à 324 Mo. En CI, les étapes qui dominent maintenant sont
le squashfs (24 s), l'installation des paquets (23 s) et `debootstrap` (14 s) ;
en local, le squashfs (51 s) et la génération de l'initramfs (15 s).

Ce qui reste n'est plus du gaspillage mais du volume : 700 Mo installés, dont
**267 Mo de micrologiciels** et 108 Mo de modules noyau. Les compresser prend
le temps que ça prend. Écarter les micrologiciels des cartes Wi-Fi 6/6E/7
(`ath11k`, `ath12k`, `rtw89`) ramènerait le squashfs de 266 à 236 Mio et de
53 à 41 s, mesuré — mais ce sont les cartes des portables de 2021-2022, qui
arrivent aujourd'hui dans un circuit de réemploi, et un poste dont la carte
marche serait alors remonté « wifi non opérationnel ». Douze secondes de
construction ne valent pas cette mesure fausse : voir *Le Wi-Fi : écarté, puis
réintégré sur constat d'erreur*.

### Le réglage du bloc, mesuré

Même chroot, même contenu, quatre réglages :

| Réglage | Taille | Durée |
|---|---|---|
| `zstd` 19, blocs de 128 Kio *(ancien)* | 295 067 648 o | 59 s |
| `zstd` 22, blocs de 128 Kio | 295 051 264 o | 74 s |
| **`zstd` 22, blocs de 1 Mio** *(bloc retenu)* | **276 103 168 o** | 57 s |
| `xz`, blocs de 1 Mio | 261 079 040 o | 50 s |

C'est la **taille de bloc** qui a repris 18 Mo, et un peu plus vite, parce
qu'il y a moins de blocs à compresser. `xz` reprendrait encore 14 Mo et se
construit même plus vite ici, mais il décompresse plusieurs fois plus lentement,
à chaque démarrage de chaque poste : le défaut reste `zstd`.

Deux phases dominent : l'installation des paquets et le squashfs. Elles sont
toutes deux proportionnelles à la taille de l'image, ce qui fait de la
minimisation le principal levier sur le temps de construction — l'installation
est passée de 150 s à 71 s en retirant X et firefox.

### Itérer : `KILLBIT_RAPIDE=1`

Corriger trois lignes dans `overlay/` et vouloir l'image pour les essayer ne
justifie pas de repasser par apt, la purge et l'initramfs : rien de tout cela
ne dépend de ce dépôt.

```bash
sudo KILLBIT_RAPIDE=1 ./build-iso.sh
```

reprend le chroot tel quel, refait killbit, l'overlay et les réglages, puis le
squashfs et l'ISO : **54 s** au lieu de 98. Avec `KILLBIT_SQUASHFS_LEVEL=15`
en plus, une vingtaine de secondes.

Ce n'est pas un mode de publication, et le script fait en sorte qu'on ne
puisse pas s'y tromper :

- il refuse de démarrer sans chroot déjà construit, et sans les artefacts
  d'amorçage de la construction précédente ;
- `/etc/killbit-image-release` porte `construction=rapide`, que l'écran
  d'accueil de l'image affiche ;
- la **CI refuse** une image qui ne porte pas `construction=complete`.

L'image ainsi produite dépend de l'état du chroot, qui peut dater de plusieurs
semaines et ne porte pas les mises à jour de sécurité parues depuis.

---

## 3. Décisions structurantes

### Base Debian 13, pas Ubuntu

Deux raisons, toutes deux vérifiées plutôt que supposées :

1. **killbit exige `GLIBC_2.38`.** Les symboles versionnés du binaire le disent
   (`readelf -V`). Debian 13 fournit 2.41. Une base Ubuntu 22.04, en 2.35, ne
   le lancerait pas du tout.
2. Debian permet de **choisir les micrologiciels un par un**, au lieu d'un
   méta-paquet qui tire tout. C'est ce qui rend possible d'embarquer le réseau
   filaire et d'écarter le reste.

Accessoirement, si le mode navigateur est réactivé : sur **Ubuntu 24.04,
`firefox` et `chromium` ne sont que des paquets de transition vers des snaps**,
inutilisables dans un debootstrap sans snapd. Debian fournit de vrais `.deb`.

L'image embarque les micrologiciels du réseau filaire et **évite les blobs
GPU** : chez Ubuntu, `linux-firmware` tire 109 Mo de nvidia et 60 Mo de
qualcomm pour un outil sans interface 3D.

### Console seule, et ce que ça a fait gagner

L'image a d'abord embarqué X, `openbox`, `xterm` et `firefox-esr`, pour pouvoir
afficher plus tard la page d'état locale de killbit. Cette page n'existe pas, et
la mesure est sans appel — tailles installées dans une base trixie, obtenues en
simulant l'installation :

| Jeu de paquets | Paquets | Installé |
|---|---|---|
| Tout (X + openbox + xterm + firefox) | 307 | **1101 Mo** |
| sans firefox | 280 | 775 Mo |
| **sans firefox ni X** | **107** | **374 Mo** |

Les deux tiers du poids servaient une fonction qui n'avait rien à afficher.
L'image est donc console seule, et `KILLBIT_WITH_BROWSER=1` réembarque X et
firefox — **sans gestionnaire de fenêtres** — le jour où cette page existera.

### Le Wi-Fi : écarté, puis réintégré sur constat d'erreur

Le Wi-Fi a d'abord été retiré par raisonnement : l'image ne sait pas saisir un
SSID, sa configuration réseau ne couvrait que `en*` et `eth*`, donc le
micrologiciel ne pouvait servir à rien. Les 111 Mo installés de
`firmware-iwlwifi` ont été écartés sur cette base.

Le raisonnement ignorait ce que fait killbit. Les chaînes du binaire le disent,
dans `run_laptop_and_wifi_check` :

```
upower -e | grep battery            # pas de batterie -> "PC fixe, test wifi non realise"
nmcli dev wifi list 2>/dev/null     # sinon
"Le wifi de cette machine fonctionne."
"Le wifi de cette machine n'est pas operationnel."
```

Le résultat part au serveur sous `"Type":"Wifi"`. **Le Wi-Fi n'est donc pas un
moyen de connexion pour l'image, c'est une mesure matérielle du poste traité.**
Sans micrologiciel ni `wpasupplicant`, la carte ne s'initialise pas, `nmcli` ne
renvoie rien, et chaque portable passé en atelier est enregistré comme ayant un
Wi-Fi en panne. Le défaut a été constaté en atelier, pas déduit.

Les micrologiciels Wi-Fi sont donc embarqués, avec `wpasupplicant` — sans lui
NetworkManager ne pilote aucune carte — et `wireless-regdb`, sans quoi le
balayage est restreint ou refusé.

| Paquet | `.deb` | Installé | Couvre |
|---|---|---|---|
| `firmware-iwlwifi` | 15,9 Mo | 111 Mo | Intel, majoritaire sur le parc professionnel |
| `firmware-atheros` | 28,1 Mo | 95 Mo | ath10k, ath11k, ath12k (ath9k est dans le noyau) |
| `firmware-brcm80211` | 5,1 Mo | 18 Mo | Broadcom : Mac et grand public |
| `firmware-libertas` | 3,5 Mo | 11 Mo | Marvell |
| `wpasupplicant` + dépendances | 1,7 Mo | 4,6 Mo | pilotage des cartes par NetworkManager |
| `wireless-regdb` | 0,01 Mo | 0,04 Mo | base réglementaire |

`firmware-ti-connectivity` est écarté : wl12xx équipe des cartes embarquées, pas
les portables d'un parc de réemploi.

**Le coût réel est mesuré, pas calculé** : l'ISO passe de 233 à 338 Mo, soit
**+105 Mo**. La somme des `.deb` (54 Mo) aurait fait espérer moitié moins, mais
squashfs en zstd par blocs de 128 Kio ne retrouve pas la compression d'un `.deb`
en xz à dictionnaire large. Les 267 Mo de `/usr/lib/firmware` installés se
répartissent ainsi : `iwlwifi` 96 Mo, `ath11k` 63 Mo, `ath10k` 19 Mo,
`rtw89` 15 Mo, `brcm` 12 Mo, `mrvl` 9,3 Mo.

`KILLBIT_WITH_WIFI=0` reconstruit l'image sans rien de tout cela, en sachant que
tous les rapports porteront alors « wifi non opérationnel ».

### Ce que « wifi non opérationnel » veut dire exactement

Un Latitude 5590 démarré en PXE depuis le serveur BITS a été remonté « wifi non
opérationnel » alors qu'une clé Ubuntu live y fait marcher le Wi-Fi. La
question « que mesure killbit, au juste ? » a été tranchée par le
désassemblage, puis par la mesure en machine virtuelle, cas par cas.

Le binaire capture la sortie de `nmcli dev wifi list` et teste si elle est
**vide** (`cmpq $0x0,0xc8(%rsp)`). Or `nmcli` imprime son en-tête de colonnes —
126 octets — dès qu'**une interface sans fil existe**, quel que soit son état :

| Situation du poste | `nmcli dev wifi list` | Verdict de killbit |
|---|---|---|
| Carte présente, associée | liste des réseaux | fonctionne |
| Carte présente, aucun réseau en vue | en-tête seul, 126 octets | fonctionne |
| Radio éteinte (`nmcli radio wifi off`) | en-tête seul | fonctionne |
| Carte bloquée par `rfkill` (soft ou hard) | en-tête seul | fonctionne |
| Carte non gérée par NetworkManager | en-tête seul | fonctionne |
| **Aucune interface sans fil dans le noyau** | **rien** | **non opérationnel** |

Le verdict ne porte donc pas sur l'état de la carte : il dit que **le noyau n'a
enregistré aucune interface sans fil**. Deux hypothèses ont été écartées par la
mesure :

- le piège `ifupdown` du démarrage par le réseau — l'initramfs n'écrit une
  entrée `manual` que pour les interfaces présentes à cet instant, et
  l'initramfs de l'image ne contient **aucun** pilote sans fil (865 modules,
  ni `iwlwifi`, ni `ath10k`, ni `cfg80211`) : un `wlan*` ne peut pas y figurer ;
- un micrologiciel absent de l'image : `iwlwifi-8265`, `ath10k/QCA6174` hw2.1
  et hw3.0 — les deux cartes possibles du 5590 — sont bien dans le squashfs.

Restent, sur le poste lui-même : carte désactivée dans le firmware, pilote qui
refuse d'initialiser la carte (un `board-2.bin` trop ancien pour une DW1820A
expliquerait « Ubuntu marche, pas nous »), ou interface apparue après le
passage de killbit. **Ces trois-là ne se tranchent que devant la machine**,
d'où `rfkill` et `iw` dans l'image et la section Wi-Fi du rapport de
configuration : `lspci -nnk` pour savoir si la carte est vue et par quel
pilote, le journal du noyau pour le micrologiciel, `rfkill` pour les blocages,
`iw dev` pour un `phy` enregistré sans interface réseau.

Ces deux commandes ne **réparent** rien : elles rendent le défaut lisible sur
place, ce qui n'était possible depuis aucune console de l'image.

### Remonter l'état du poste à BITS, sans jamais gêner l'effacement

L'interface web de BITS affiche les postes qu'elle a démarrés ; elle ne savait
rien de ce qu'ils faisaient une fois Killbit lancé. L'image le lui dit
désormais, et toute la conception tient dans une contrainte : **l'effacement
prime sur la remontée**, toujours.

- `killbit-bits.sh` rend **toujours** 0 et n'écrit jamais sur la sortie
  standard — il est appelé depuis un front qui dessine un écran, et depuis une
  console que killbit occupe ;
- tous les envois partent en arrière-plan, **sauf le dernier** : celui qui
  porte `resultat`, attendu au plus 5 secondes, parce que l'opérateur peut
  éteindre le poste juste après ;
- l'adresse vient de la ligne du noyau, qui n'est pas une source sûre : elle
  est confrontée à `^https?://[A-Za-z0-9._~-]+(:[0-9]{1,5})?(/…)?$` avant tout
  usage, et l'identifiant est nettoyé de ce que l'API refuse plutôt que
  d'envoyer une requête vouée à un 400 ;
- **la progression n'est pas inventée.** Pendant l'effacement, killbit tient la
  console : le seul état observable est ce qu'il écrit, et le journal du
  passage le reçoit en direct (`script -a`). Un suiveur en relit la fin toutes
  les 20 secondes et en tire le support en cours et un pourcentage **s'il y en
  a un**. Sans pourcentage lisible, le champ est omis : BITS n'affiche alors
  pas de barre, ce qui vaut mieux qu'une barre fausse sur une opération
  irréversible.

Les étapes envoyées : `Recapitulatif` quand il s'affiche (et `Annulé par
l'opérateur` si l'opérateur le refuse), `Inventaire` — avec l'état du Wi-Fi en
message, puisque c'est la mesure qui a fait douter de l'image —, `Effacement`
puis `Effacement /dev/…` toutes les 20 secondes, et `Termine` avec `succès` ou
`échec` selon le code rendu par killbit.

`tests/bits-etat-test.sh` tient tout cela : faux serveur BITS en python sur la
boucle locale, pas d'image, pas de machine virtuelle, verdict en quelques
secondes. Il vérifie aussi l'inverse de la fonction — qu'**aucune** requête ne
part sans `bits_serveur=`, ni vers une adresse mal formée — et que le script
rend la main immédiatement quand le serveur est mort.

### Lire la licence Windows dans le firmware

Depuis Windows 8, la clé OEM d'un poste est dans une table ACPI `MSDM`, que le
noyau expose en `/sys/firmware/acpi/tables/MSDM` (mode `0400`, donc root).
Structure vérifiée octet par octet sur une machine Dell :

```
0x00  en-tete ACPI standard, 36 octets  ("MSDM", longueur, OEMID "DELL", ...)
0x24  structure SLS : version, reserve, type de donnee, reserve
0x34  longueur de la donnee : 29
0x38  la cle, 29 octets ASCII, sans fin de ligne : XXXXX-XXXXX-XXXXX-XXXXX-XXXXX
```

Le script lit la **longueur déclarée** plutôt que de supposer 29, puis vérifie
le format avant d'afficher quoi que ce soit. Deux conséquences pour l'atelier :

- la clé **survit à l'effacement**, puisqu'elle n'est pas sur le disque ;
- un poste plus ancien n'a qu'une table `SLIC` — un marqueur OEM **sans clé**,
  celle-ci étant sur l'étiquette collée. Le rapport le dit explicitement, pour
  que l'étiquette soit relevée avant que la coque ne parte.

### L'heure du poste décide du sort du passage

Constaté à l'atelier le 2026-12-12 : killbit rendait
`SSL certificate or SSH remote key was not ok` et sortait en code 1, sans rien
effacer. C'est le texte de libcurl pour l'erreur 60,
`CURLE_PEER_FAILED_VERIFICATION`. Mesures faites ce jour-là, dans le chroot de l'image :

| Ce qui a été mesuré | Résultat |
|---|---|
| `curl https://actionnumeriquesolidaire.org` depuis le chroot | `http=200 ssl_verify=0` |
| Magasin d'autorités de l'image | 148 certificats, ISRG Root X1 et X2 présents |
| Les six hôtes présents dans les chaînes du binaire | tous vérifiés, 200 |
| La même requête, horloge reculée (`faketime`) | `curl: (60) certificate is not yet valid` |
| La chaîne du serveur, vérifiée `-attime` à 2026-11-01, 2024, 2016, 1970 | erreur 9, *certificate is not yet valid* |
| Le binaire killbit embarqué par `v0.4.1`, `v0.5.0` et `v0.5.1` | **le même** : `d4954395…`, inchangé en amont depuis le 2026-11-30 |

Donc : ni le magasin d'autorités, ni le serveur, ni la version de killbit. Le
certificat du serveur a été émis le 19/11 à 08:17 UTC, et toute horloge
antérieure le refuse. Ce sont des certificats Let's Encrypt de 90 jours, et les
six hôtes du binaire ont tous été renouvelés dans les six dernières semaines :
un poste en retard d'un mois échoue partout.

Or l'image n'avait **aucune source d'heure** : ni `systemd-timesyncd`, ni
`chrony`, ni `ntp` ; `hwclock.service` est masqué dans Debian ; pas de
`/usr/lib/clock-epoch`. L'heure était celle du firmware, telle quelle — c'est
exactement ce qui n'est pas fiable sur un poste à reconditionner.

Trois filets, et il en faut trois :

- `killbit-horloge.service` **relève** l'heure jusqu'à la date de construction
  de l'image, au démarrage, hors ligne. Il n'avance l'horloge que vers l'avant :
  une machine à l'heure juste n'est jamais reculée (c'est le contrôle central
  de `tests/horloge-test.sh`) ;
- `systemd-timesyncd` donne l'heure **juste** dès que le réseau répond. Coût
  mesuré dans ce chroot : 1 paquet, 93 ko de `.deb`, 203 ko installés, aucune
  dépendance nouvelle. C'est lui, et lui seul, qui couvre une image de plus de
  90 jours, dont le plancher précéderait le certificat du jour ;
- `killbit-horloge.sh --ntp`, second `ExecStart` de la même unité, **donne à
  timesyncd un serveur joignable** quand le réseau est fermé : l'hôte de
  `bits_serveur=`, en tête de `NTP=`, le pool Debian derrière.

Ce troisième filet vient d'une remarque de BITS, vérifiée dans le chroot le
2026-12-13 : un poste PXE sur réseau fermé n'apprend **pas** le serveur de temps
annoncé en DHCP.

| Ce qui a été mesuré | Résultat |
|---|---|
| Dispatcher NetworkManager pour l'heure | aucun — `dispatcher.d/` ne contient que `no-wait.d`, `pre-down.d`, `pre-up.d` |
| `/etc/systemd/timesyncd.conf` | `[Time]` seul, tout est commenté |
| Serveurs compilés dans timesyncd | `0..3.debian.pool.ntp.org`, et rien d'autre |

L'option DHCP 42 n'est lue que par `systemd-networkd`, et le front a besoin du
`nmcli` de NetworkManager : elle ne sera donc jamais vue. D'où la surcharge
écrite dans `/run/systemd/timesyncd.conf.d/killbit-bits.conf` au démarrage, puis
la relance de timesyncd — qui a déjà démarré à ce moment-là, étant voulu par
`sysinit.target`.

Deux choix à ne pas défaire : le serveur de BITS et le pool sont dans **la même
liste** `NTP=`, parce qu'un `NTP=` renseigné annule `FallbackNTP` — un serveur
BITS muet priverait alors le poste d'une heure qu'il avait ; et l'hôte est
validé contre `^[A-Za-z0-9]([A-Za-z0-9._-]*[A-Za-z0-9])?$` avant d'être écrit,
la ligne du noyau n'étant pas une source sûre. Comme `killbit-bits.sh`, ce mode
rend **toujours 0** : pas de serveur, `/run` en lecture seule, relance refusée —
le poste garde son plancher et le journal dit pourquoi.

Vérifié en machine virtuelle, horloge du firmware réglée sur 2016 :

```
systemd la remonte d'abord a sa propre epoque de compilation .. 2026-04-13
killbit-horloge la porte a la date de construction de l'image .. 2026-12-12 12:29
systemd-timesyncd la porte a l'heure reelle ................... 2026-12-12 12:34
```

L'époque de systemd, huit mois avant le certificat du serveur, est la raison
pour laquelle la panne existe malgré elle : systemd pose bien un plancher, mais
trop bas.

**Piège, tombé dedans une fois** : l'unité du plancher portait
`Before=systemd-timesyncd.service`. timesyncd étant voulu par `sysinit.target`,
que `multi-user.target` attend, cela ferme un cycle — et systemd le tranche en
**supprimant timesyncd** : `Ordering cycle found, skipping
systemd-timesyncd.service`. L'image perdait le NTP sans un mot, et il ne
restait que le plancher. Vu dans le journal série d'une machine virtuelle, pas
dans un test.

### Les prérequis sont déduits du binaire

Rien n'a été deviné :

```bash
readelf -d killbit   # libcurl.so.4, libsodium.so.23, libstdc++.so.6, libgcc_s.so.1
readelf -V killbit   # GLIBC_2.38 au plus haut
strings  killbit     # hdparm, nvme, smartctl, blkdiscard, lsblk, udevadm
```

Les endpoints HTTPS trouvés dans les chaînes imposent le réseau et
`ca-certificates`. Le binaire n'a **jamais été exécuté** pour cette analyse.

### Pièges déjà rencontrés, et leur correctif

| Piège | Symptôme | Correctif dans le script |
|---|---|---|
| `systemd-sysv` absent | **Kernel panic : « Attempted to kill init »**. `minbase` + `--no-install-recommends` ne fournissent pas `/sbin/init`. | Paquet listé explicitement |
| Pilotes d'entrée X | Clavier et souris inertes sous X | `xserver-xorg-input-libinput` listé explicitement — ne concerne plus que `KILLBIT_WITH_BROWSER=1` |
| `xauth` absent | `startx` échoue | Idem, mode navigateur seulement |
| Disposition clavier US | Saisir `https://` et un identifiant au clavier AZERTY devient une épreuve | `/etc/default/keyboard` écrit par le script, `KILLBIT_KEYMAP` (défaut `fr`) |
| `/etc/resolv.conf` supprimé | Plus aucune résolution DNS, donc aucune remontée de rapport | Remplacé par un lien vers `stub-resolv.conf` |
| `/etc/netplan` vide, réseau non configuré | L'image démarre sans adresse IP | Fichier `systemd-networkd` dans l'overlay |
| `cp -a` de l'overlay | Fichiers exécutés en root appartenant à l'UID 1000 | Boucle `chown root:root` |
| `/etc/network` inexistant | `live-boot` affiche une erreur inquiétante au démarrage | Dossier vide dans l'overlay |
| Trousseau Debian absent sur hôte Ubuntu | debootstrap échoue sur une erreur GPG peu claire | Détection précoce, message avec la commande qui corrige |
| `set prefix` vers l'ISO dans le GRUB embarqué | **GRUB tombe sur son invite** : `configfile.mod not found`. L'ISO ne démarre pas en UEFI. | `search` seul ; `grub-mkstandalone` garde ses modules dans son memdisk |
| Aucune source d'heure dans l'image | killbit rend `SSL certificate or SSH remote key was not ok` et sort en **code 1 sans rien effacer**, sur un poste dont l'horloge a reculé : le certificat du serveur est vu *pas encore valide*. Rien à l'écran ne nomme l'heure. | `systemd-timesyncd` dans les paquets, `killbit-horloge.service` comme filet hors ligne, et l'heure affichée au premier écran du front |
| Deux noyaux dans un chroot réutilisé | **ISO de 414 Mo au lieu de 323**. Après une montée de version de `linux-image-amd64`, l'ancien noyau reste installé : 108 Mo de modules, 42 Mo d'initramfs et son `vmlinuz`, embarqués dans le squashfs pour rien. Une construction neuve n'a qu'un noyau : la CI ne pouvait pas l'attraper. | Étape « Purge des noyaux surnuméraires », avant la régénération de l'initramfs : tout `linux-image-<version>` que `linux-image-amd64` ne tire pas est purgé |

---

## 4. L'overlay

Tout ce qui est propre à l'image vit dans `overlay/`, recopié tel quel à la
racine du chroot.

| Chemin | Rôle |
|---|---|
| `root/.bash_profile` | Charge d'abord `.bashrc` — bash ne le lit pas de lui-même pour un shell de connexion, et sans cela les consoles de secours n'auraient ni l'invite, ni `aide`, ni `guide`. Puis, sur `tty1` **uniquement**, enchaîne sur le front : `killbit-guide.sh` s'il est présent, sinon `startx` en mode navigateur, sinon l'accueil en texte. Le choix se fait sur la **présence des fichiers**, pas sur un drapeau de construction. Les autres consoles s'arrêtent avant et rendent un shell : c'est la sortie de secours. |
| `root/.bashrc` | Invite (`killbit` en rouge vif, ce que le test du front cherche à l'écran), réglages d'historique, alias `aide`, `guide` et `inventaire`. |
| `root/.bash_history` | **Généré par le script**, pas présent dans l'overlay : il dérive de `KILLBIT_REPORT_URL`, pour que l'écran d'accueil et l'historique ne puissent pas diverger. Dernière ligne = première flèche vers le haut (`guide`), avant-dernière = la commande d'effacement. `inventaire` est volontairement placé **avant** elle, pour ne pas décaler ce geste-là. |
| `root/.xinitrc` | Mode navigateur uniquement, et **sans gestionnaire de fenêtres**. Retiré de l'image en mode console, pour que le chemin de démarrage reste sans ambiguïté. |
| `usr/local/sbin/killbit-session.sh` | Écran d'accueil en texte : identité de l'image, réseau, supports, commande à lancer. Puis un shell interactif. `--aide-seule` pour le réafficher. |
| `usr/local/sbin/killbit-guide.sh` | Front ncurses (`dialog`) : configuration du poste, saisie de l'identifiant, récapitulatif **à valider** (pas de décompte), `killbit --yes`, journal dans `/var/log/killbit/`. Rappelle `Ctrl+Alt+F2` dans la bordure basse de chaque boîte. |
| `etc/systemd/system/killbit-ready.service` | Émet `KILLBIT-IMAGE-READY` sur la console série. C'est ce que le test d'amorçage attend. |
| `usr/local/sbin/killbit-inventaire.sh` | Rapport de configuration lu **avant** l'effacement : mémoire emplacement par emplacement (`dmidecode -t 17`), disques avec leur nature, licence Windows OEM du firmware (table ACPI `MSDM`, sinon marqueur `SLIC`), section Wi-Fi (`lspci`, `rfkill`, `nmcli`, `iw`, journal du noyau), adresses IP. `--resume` en rend les quatre lignes du récapitulatif, `--disques` la liste des supports, `--licence` la seule licence. Ne lit que le matériel, n'écrit rien. |
| `usr/local/sbin/killbit-horloge.sh` | Plancher et verdict d'horloge. `--plancher` avance l'heure jusqu'au `built=` de `/etc/killbit-image-release` si elle lui est antérieure, **jamais l'inverse** ; `--ntp` écrit l'hôte de `bits_serveur=` en tête de `NTP=` pour timesyncd, le pool Debian derrière, et rend toujours 0 ; `--resume` rend la ligne `Horloge` du front ; `--complet` la section du rapport. `KILLBIT_RELEASE`, `KILLBIT_HORLOGE_MAINTENANT`, `KILLBIT_HORLOGE_REGLER`, `KILLBIT_HORLOGE_NTP`, `KILLBIT_HORLOGE_CMDLINE`, `KILLBIT_HORLOGE_DROPIN` et `KILLBIT_HORLOGE_RELANCE` le rendent testable sans toucher ni à l'horloge ni au timesyncd de la machine. |
| `etc/systemd/system/killbit-horloge.service` | Lance le plancher, puis `--ntp`, avant le marqueur de disponibilité, les consoles et NetworkManager. Surtout **pas** `Before=systemd-timesyncd.service` : voir le piège du cycle plus haut. |
| `usr/local/sbin/killbit-bits.sh` | Remontée d'état au serveur BITS (`POST <bits_serveur>/api/postes/etat`, en-tête `X-BITS-Requete: 1`). L'adresse est lue sur la ligne du noyau (`bits_serveur=`, posé par le menu PXE de BITS) et validée avant usage ; absente, le script sort aussitôt. Rend **toujours** 0, ne parle jamais sur la sortie standard, `curl -m 5` : il ne peut ni bloquer ni ralentir un effacement. `KILLBIT_BITS_CMDLINE` permet de le tester hors d'un poste réel. |
| `usr/local/sbin/killbit-dns-netboot.sh` | Donne à `systemd-resolved` le DNS reçu en DHCP par l'initramfs quand le poste a démarré par le réseau. Sans lui, un poste en PXE/NFS ne résout plus aucun nom. |
| `etc/systemd/system/killbit-dns-netboot.service` | Lance le précédent, conditionné à la présence de `/run/net-*.conf`, avant le marqueur de disponibilité et avant les consoles. |
| `etc/network/` | Dossier vide, voir le tableau des pièges. |

Le fichier `systemd-networkd` qui portait le DHCP a été retiré : killbit appelle
`nmcli dev wifi list`, NetworkManager doit donc tourner, et deux gestionnaires
réseau sur les mêmes interfaces se gênent. NetworkManager gère les interfaces,
`systemd-resolved` le DNS.

### Le DNS d'un poste démarré par le réseau

Cette combinaison a un angle mort, et il ne se voit que par PXE. Constaté sur
matériel réel derrière un serveur BITS en mode passerelle : le live démarre,
monte sa racine NFS, obtient son adresse et sa route — et ne résout plus un
seul nom. `killbit` s'arrête sur « Impossible de contacter le serveur », sans
rien effacer, sans rien qui désigne le DNS.

La chaîne, dans l'ordre :

1. en netboot, c'est **l'initramfs** qui configure la carte (`ipconfig`,
   `ip=dhcp`) — il écrit tout ce qu'il a reçu dans `/run/net-<carte>.conf`,
   fichier que `/run` transporte tel quel jusqu'au système démarré ;
2. `live-boot` écrit ensuite `iface <carte> inet manual` dans
   `/etc/network/interfaces` (`9990-netbase.sh`), **volontairement** : si
   quelqu'un reconfigurait cette carte, le système perdrait la racine NFS qu'il
   est en train d'exécuter ;
3. le greffon `ifupdown` de NetworkManager est en `managed=false` : toute carte
   nommée dans `/etc/network/interfaces` est donc laissée de côté
   (`nmcli dev` → `unmanaged`) ;
4. NetworkManager étant la seule source de DNS de l'image, `resolved` n'a
   **aucun serveur amont**, et `/etc/resolv.conf` pointe sur son stub en
   `127.0.0.53` : la libc interroge donc un résolveur qui n'a personne à qui
   demander.

Ce diagnostic a demandé un labo parce que le poste n'avait pas de quoi le
poser lui-même : ni `ping` ni `nslookup` n'étaient dans l'image. Les deux y sont
depuis la `v0.3.1` (`iputils-ping` et `bind9-dnsutils`, 8,3 Mo installés) :
`ping` sur une adresse IP sépare la panne réseau de la panne de résolution, et
`nslookup` dit quel serveur a répondu, ou qu'aucun n'a été interrogé.

Rien de tout cela n'est un défaut de l'image prise séparément : chaque maillon
fait ce qu'il doit. `killbit-dns-netboot.service` relit `/run/net-*.conf` et
transmet le DNS à `resolved` (`resolvectl dns`, `default-route`, `domain`).
**Il ne touche ni la carte, ni ses adresses, ni ses routes** — rien qui puisse
couper la racine NFS. Hors netboot, il n'y a pas de `/run/net-*.conf` et le
service ne fait rien.

Mesuré en labo, poste en netboot NFS derrière un `dnsmasq` qui fait DHCP
complet et relais DNS :

| | Sans le service | Avec |
|---|---|---|
| `nmcli dev` | `ens3 unmanaged` | `ens3 unmanaged` (inchangé, et c'est voulu) |
| `resolvectl status` | aucun serveur, `-DefaultRoute` | `DNS Servers: 192.168.80.1`, `+DefaultRoute` |
| `getent hosts` | rien | l'adresse |
| `curl https://…` | « Could not resolve host » | `200` |
| Requête vue par le serveur | **aucune** | `query[A] … from 192.168.80.157` |

`tests/netboot-dns-test.sh <image.iso>` refait ce labo et rend un verdict. Il
demande `sudo`, `nfs-kernel-server`, `dnsmasq-base` et `qemu-system-x86` : il
monte l'ISO, en sort noyau, initrd et squashfs, les sert en NFS, crée un pont
avec un `dnsmasq` **hors ligne** (il résout lui-même un nom fabriqué), et
démarre le poste avec la ligne de commande du menu iPXE. Le poste pose son
propre diagnostic : `live-config.hooks=file://…` lui fait exécuter un script
déposé sur le média, qui écrit ses mesures sur le port série — l'image sous
test n'est pas modifiée, et le verdict porte sur du texte, pas sur une image
d'écran. Le test échoue bien sur une image sans le service.

Ce test ne tourne pas en CI : un serveur NFS et un pont sur le runner pour un
défaut qui se contrôle autrement. La CI vérifie que le script est présent et
exécutable, que l'unité est activée, et qu'elle est **toujours conditionnée** à
`/run/net-*.conf` — sans quoi elle irait réécrire le DNS d'un poste démarré sur
clé, où NetworkManager fait déjà le travail.

### Un seul front, et ce qu'il promet

Il y a eu deux images jusqu'à la `v0.2.0`, choisies par `KILLBIT_FRONT` : une
guidée, une qui rendait simplement un shell. Elles ne différaient que par un
paquet, `dialog`, et par la présence de `killbit-guide.sh`. Cela faisait deux
ISO à télécharger, deux constructions à tester et une question de plus à
l'atelier, pour un seul comportement réellement différent — et ce comportement
est maintenant **dans** l'image unique, à `Ctrl+Alt+F2`.

| | Front (`tty1`) | Consoles de secours (`tty2`, `tty3`) |
|---|---|---|
| Au démarrage | front ncurses plein écran | shell root, déjà connecté |
| Saisie | l'identifiant du poste, et rien d'autre | l'opérateur tape la commande, pré-remplie dans l'historique |
| Appel de killbit | **avec `--yes`** : killbit ne demande plus rien | sans `--yes` : killbit garde toutes ses confirmations |
| Confirmations avant écriture | **une seule**, celle du front : `Effacer maintenant` | celles de killbit |

`--yes` est le but du front : enchaîner les postes sans répondre à une série de
questions. Mais `--yes` signifie aussi que killbit n'en posera **aucune**, pas
même avant d'écrire. La seule confirmation de l'image est donc celle du front,
et c'est la raison pour laquelle elle est formelle.

Trois écrans par poste, dans cet ordre :

1. **la configuration du poste** (`configuration_ecran`), affichée avant qu'on
   demande quoi que ce soit : modèle, mémoire, supports, état du Wi-Fi, et la
   **licence Windows du firmware**. Elle est là parce que c'est le seul moment
   où elle peut l'être — sur un poste d'avant Windows 8, la clé n'existe que
   sur l'étiquette collée. `Detail` ouvre le rapport complet, `Quitter` et
   `Echap` rendent la main en ligne de commande ;
2. **la saisie de l'identifiant** ;
3. **le récapitulatif** — identifiant, configuration en résumé, serveur, et la
   **liste des disques qui vont être effacés** avec leur nature, taille, modèle
   et numéro de série — qui est un `dialog --yesno` avec `--defaultno` : le
   curseur est sur `Annuler`, et il faut aller chercher `Effacer maintenant`.

**Il n'y a pas de décompte.** Jusqu'à la `v0.4.1`, cet écran était un
`dialog --pause` de 8 secondes qui rendait 0 à l'expiration : l'effacement
partait tout seul, et seul `Echap` l'empêchait. Le choix tenait en un
argument — un geste de moins par poste — qui ne vaut pas devant une opération
irréversible : un poste démarré par mégarde, un opérateur qui lit l'écran de
travers, une touche frappée par réflexe, et huit secondes plus tard les
disques sont partis. Depuis la `v0.5.0`, l'écran attend, aussi longtemps
qu'il faut.

Ce que cette validation ne rattrape pas, et qu'aucun écran ne rattraperait :
un identifiant **juste** saisi sur le **mauvais poste**.

Le front se retire de son propre chemin dans deux cas : `dialog` absent de
l'image, ou pas de terminal de contrôle. Il bascule alors sur l'accueil en
texte, parce qu'un poste d'atelier qui démarre sur un écran noir serait pire
qu'un poste sans front.

### Les sorties de secours

Depuis qu'il n'y a plus qu'une image, le shell doit être atteignable **depuis**
le front. Trois chemins, dont un seul est inconditionnel :

| Chemin | Disponible quand | Mécanisme |
|---|---|---|
| `Ctrl+Alt+F2`, `Ctrl+Alt+F3` | **toujours**, y compris pendant que killbit écrit | `getty@tty2` et `getty@tty3` activées, avec `agetty --autologin root` |
| `Echap` sur l'écran de saisie | le front a la main | `demander_id` rend 1, le front `exec` l'accueil en texte |
| `Shell` en fin de passage | le front a la main | bouton `--cancel-label` du menu |

L'autologin n'est pas un confort : le compte root de l'image **n'a pas de mot
de passe**, donc une console avec invite de connexion serait infranchissable.
C'est aussi pourquoi `tty4` à `tty6`, que logind ouvre sans ce réglage, ne
servent à rien.

Le front rappelle `Ctrl+Alt+F2` dans la **bordure basse de chaque boîte**
(`--hline`), récapitulatif compris : une sortie que personne ne connaît n'est
pas une sortie.

`Ctrl+Alt+F1` ramène au front, dans l'état où il était — le noyau conserve
l'écran de chaque console, rien n'est redessiné. La commande `guide` y ramène
aussi, et c'est la dernière ligne de l'historique, donc la première flèche vers
le haut.

---

## 5. Construire localement

```bash
sudo ./build-iso.sh /chemin/killbit-live.iso
```

Hôte requis : `debootstrap`, `debian-archive-keyring`, `squashfs-tools`,
`xorriso`. Rien de plus : les chargeurs BIOS **et** UEFI sont construits dans le
chroot et leurs artefacts en sont extraits.

| Variable | Défaut | Rôle |
|---|---|---|
| `KILLBIT_URL` | dépôt ANS-public | Binaire à embarquer |
| `KILLBIT_SHA256` | vide | Empreinte attendue ; échec si différente |
| `KILLBIT_REPORT_URL` | `https://actionnumeriquesolidaire.org` | Adresse de remontée, pré-remplie dans l'historique du shell et affichée à l'accueil |
| `KILLBIT_KEYMAP` | `fr` | Disposition clavier de la console |
| `KILLBIT_STUB_BUILD_DEPS` | `1` | `0` réembarque la vraie chaîne de compilation que killbit réclame, à la place des quatre paquets vides : +88 Mo d'ISO |
| `KILLBIT_WITH_WIFI` | `1` | `0` retire micrologiciels Wi-Fi et `wpasupplicant` ; tous les rapports porteront alors « wifi non opérationnel » |
| `KILLBIT_WITH_BROWSER` | `0` | `1` réembarque X et firefox, sans gestionnaire de fenêtres |
| `KILLBIT_SQUASHFS_COMP` | `zstd` | Compression du squashfs (`xz` pour une vingtaine de Mo de moins, au prix du temps de construction et de décompression) |
| `KILLBIT_SQUASHFS_LEVEL` | `22` | Niveau de compression. Sans effet mesurable ici, voir le tableau |
| `KILLBIT_SQUASHFS_BLOCK` | `1M` | Taille de bloc. C'est **elle** qui compte |
| `KILLBIT_ISO_WORK` | `/srv/killbit-iso-build` | Répertoire de travail |
| `KILLBIT_DISTRO` | `trixie` | Suite Debian |

Supprimer le répertoire de travail force un debootstrap complet ; le conserver
rend les rebuilds très rapides.

---

## 6. Tester

```bash
tests/boot-test.sh killbit-live.iso bios
tests/boot-test.sh killbit-live.iso uefi
```

Le script démarre l'ISO dans QEMU et attend le marqueur `KILLBIT-IMAGE-READY`.
Il surveille aussi les motifs d'échec (`Kernel panic`, `emergency mode`…) pour
échouer tout de suite plutôt qu'au bout du délai. Il utilise KVM si disponible,
sinon l'émulation — environ deux minutes et demie dans ce cas.

Trois tests ne demandent **ni image ni machine virtuelle** et rendent leur
verdict en quelques secondes. La CI les mène en parallèle de la construction :

```bash
tests/bits-etat-test.sh        # remontee BITS : faux serveur en python
tests/licence-windows-test.sh  # licence Windows : tables ACPI de synthese
tests/horloge-test.sh          # plancher d'horloge, verdict, serveur de temps
```

Le dernier ne touche **jamais** à l'heure de la machine qui l'exécute :
`KILLBIT_HORLOGE_MAINTENANT` impose l'heure vue par le script,
`KILLBIT_HORLOGE_REGLER` remplace `date -s` par une commande qui se contente
d'écrire ce qu'elle aurait réglé. Son contrôle central n'est pas qu'une horloge
en retard soit avancée, mais qu'une horloge **juste ne soit jamais reculée** :
un plancher qui ramènerait chaque poste à la date de construction de l'image
casserait le NTP au lieu de le secourir. Il vérifie aussi le troisième filet
sans toucher au `timesyncd` de la machine : `KILLBIT_HORLOGE_CMDLINE` remplace
`/proc/cmdline`, `KILLBIT_HORLOGE_DROPIN` le dossier de surcharge et
`KILLBIT_HORLOGE_RELANCE` la relance du service.

### Le front guidé

```bash
tests/front-test.sh killbit-live.iso captures/
```

Un contrôle de contenu voit les fichiers, pas l'écran : un `.bash_profile` qui
n'enchaîne pas ou un `dialog` qui n'ouvre rien laisserait l'opérateur devant une
console noire sur un poste prêt à être effacé. Ce test regarde donc l'écran, et
le verdict est automatique **sans OCR** :

1. il attend le marqueur, puis **que l'écran devienne bleu** — `dialog` peint le
   fond sur toute la surface, ce qu'une console en texte ne fait jamais. Le
   seuil est de 40 % de pixels bleus ; l'écran de saisie en fait 78 % ;
2. il tape `21062200075` au clavier du poste, via le moniteur QEMU. Les
   chiffres passent par `shift-<chiffre>` : la console est en AZERTY, où
   `sendkey 2` produit « é » — ce qui a au passage confirmé que la disposition
   `fr` est bien active ;
3. il valide et vérifie que **l'écran a changé**, ce qui distingue un front
   vivant d'une image figée ;
4. entre les deux, il éprouve la **sortie de secours** : `Ctrl+Alt+F2` envoyé
   au clavier du poste doit faire disparaître le bleu, et l'invite de l'image
   doit être là. Elle écrit `killbit` en **rouge vif** — une cinquantaine de
   pixels suffisent à la reconnaître, et rien d'autre dans cette image n'écrit
   en rouge sur une console en texte. Un simple écran noir ne prouverait rien,
   une invite de connexion non plus : c'est le rouge qui prouve que l'autologin
   a abouti **et** que `.bashrc` a été lu. Puis `Ctrl+Alt+F1` doit ramener le
   front, inchangé ;
5. puis il ne frappe plus rien **pendant 25 secondes** et vérifie que le
   récapitulatif est **toujours là** : c'est la promesse de l'image depuis
   qu'il n'y a plus de décompte, et l'ancien décompte de 8 secondes échouerait
   ici. Il valide alors `Effacer maintenant` — deux touches, le bouton par
   défaut étant `Annuler` — et vérifie que le bleu quitte l'écran, parce que
   killbit prend la console. Un front qui partirait seul, comme un front qui
   ne partirait jamais, échoue. La machine virtuelle est coupée dès que
   l'écran a changé.

Ce dernier point laisse killbit démarrer pour de bon, le temps d'une seconde.
Deux précautions, parce qu'un test ne doit rien casser hors de lui : le seul
support branché est un fichier creux dans un dossier temporaire, effacé à la
sortie ; et le réseau de la machine virtuelle est en `restrict=on`, donc elle
obtient bien une adresse du DHCP interne de QEMU mais ne joint ni l'hôte ni
l'extérieur — **aucun rapport de poste fictif ne peut atteindre le serveur de
l'association**.

Cette isolation suffit d'ailleurs à garantir qu'aucun octet n'est écrit :
killbit contacte son serveur **avant** d'écrire et s'arrête en code 1 s'il ne
l'atteint pas. C'est aussi pourquoi l'image dit maintenant « killbit REFUSERA
d'effacer » quand il n'y a pas d'adresse IP, au lieu d'annoncer seulement un
rapport perdu : sans réseau, un poste passé en atelier repart intact.

Les captures sont déposées en PNG dans le dossier indiqué, y compris quand le
test échoue — c'est là qu'on veut voir l'écran.

Ce test existe parce que **la vérification de contenu ne suffit pas** : une ISO
a déjà contenu tous les bons fichiers tout en paniquant au démarrage.

---

## 7. L'intégration continue

[`.github/workflows/build-iso.yml`](../.github/workflows/build-iso.yml),
sur `ubuntu-24.04`.

1. `shellcheck` sur tous les scripts du dépôt. Il est **préinstallé** sur
   l'image des runners : l'installer coûtait un `apt-get update` pour rien.
   Attention, il est appelé sans seuil de sévérité, donc une remontée `info`
   suffit à faire échouer le job — c'est voulu, mais ça surprend.
2. **Choix du disque de travail** : `/mnt`, le disque temporaire du runner, est
   bien plus grand que la racine. L'y mettre a remplacé l'étape qui supprimait
   dotnet, android et ghc pour faire de la place — elle coûtait **90 secondes**,
   soit 18 % du job, pour un besoin qui n'existe plus depuis que l'image est
   légère. Repli automatique sur `RUNNER_TEMP` si `/mnt` manque de place.
3. Construction.
4. **Contrôle El Torito** : une entrée BIOS *et* une entrée UEFI. Une ISO BIOS
   seul ne démarre pas sur du matériel post-2012 à CSM désactivé, et le défaut
   est invisible à l'œil nu.
5. **Contrôle de l'empreinte publiée** : format au nom nu, puis un
   `sha256sum -c` réel. Le `.sha256` a un temps porté le chemin du runner, ce
   qui rendait invérifiable la commande que la documentation donne pourtant.
6. **Contrôle du contenu**, en trois volets.
   Ce qui doit être là : killbit, ses outils, les trois bibliothèques, le front
   de l'opérateur, l'historique pré-rempli — la commande d'effacement y est
   cherchée littéralement — et de quoi faire aboutir le test Wi-Fi de killbit
   (`wpa_supplicant`, `regulatory.db`, micrologiciels `iwlwifi`).
   Ce qui doit avoir **disparu** : X, openbox, xterm, firefox, les outils de
   fabrication. Sans ce volet, la minimisation se déferait au premier ajout de
   paquet distrait, et personne ne le verrait.
   Et les **sorties de secours** : `getty@tty2` et `getty@tty3` activées,
   `--autologin root` dans leur réglage, et le rappel `Ctrl+Alt+F2` présent dans
   le front. Une console de secours qui demanderait un mot de passe serait
   infranchissable, et une sortie que le front n'affiche pas n'existe pas pour
   l'opérateur.
   Au même endroit, le verrou sur la chaîne de compilation : `g++`, `cc` et
   `make` doivent être **absents** du système de fichiers alors que le critère
   de killbit passe sur les seize paquets. S'ils réapparaissent, c'est qu'un
   paquet vide a été remplacé par le vrai et que l'ISO a repris 88 Mo.
7. **Amorçage UEFI et test du front, menés en parallèle** — sortie de secours
   comprise (voir § 6). Le runner n'a pas KVM : tout tourne en émulation, et
   chaque machine prend 2 vCPU. Deux machines saturent déjà les quatre vCPU du
   runner, en lancer une troisième allongerait les deux autres au lieu de
   gagner du temps.

   Il n'y a plus d'étape d'amorçage BIOS : le test du front démarre la **même
   ISO en BIOS** (pas de `-bios`, donc SeaBIOS) et attend le **même marqueur**
   avant d'aller plus loin. La garder séparément, c'était payer un troisième
   démarrage émulé pour une couverture déjà acquise — 97 s par passage.
   Mesuré : les deux étapes de test passent de 222 s enchaînées à environ
   130 s menées ensemble.
10. Publication, dans un **job distinct** : une seule release porte les deux
    images, elle attend donc les deux constructions. Prerelease glissante
    `latest` à chaque push sur `main`, release versionnée sur tag `v*`.

---

## 8. Limites connues

- **Secure Boot** : le chargeur n'est pas signé, il faut le désactiver dans le
  firmware. `shim-signed` + `grub-efi-amd64-signed` lèveraient la limite, au
  prix d'une chaîne de signature à mettre en place.
- L'URL par défaut pointe sur `refs/heads/main` : le binaire peut changer sans
  préavis. `KILLBIT_SHA256` fige une version, et l'empreinte réellement
  embarquée est toujours lisible dans `/etc/killbit-image-release`.
- L'image démarre en root avec connexion automatique, sans mot de passe. C'est
  volontaire — un outil d'atelier doit être immédiatement utilisable — mais
  cela suppose un contrôle physique de la machine.
- **L'image lance `killbit --yes`** : passé le récapitulatif, plus aucune
  question, pas même avant d'écriture. Tout le garde-fou tient dans cette
  validation — explicite, sans décompte, bouton par défaut sur `Annuler`
  depuis la `v0.5.0`. Ce qu'elle ne rattrape pas : un identifiant juste saisi
  sur le mauvais poste efface le mauvais poste. Pour un passage avec les
  confirmations de killbit, `Ctrl+Alt+F2` puis la commande de l'historique,
  qui ne porte pas `--yes`.
- **Les quatre dépendances de compilation sont des paquets vides.** Le critère
  de killbit est satisfait, sa fonction ne l'est pas : rien dans l'image ne
  compile. Sans conséquence aujourd'hui — il n'appelle aucun compilateur,
  vérifié dans ses chaînes — mais une version de killbit qui compilerait
  échouerait là sans qu'aucun message d'absence de paquet n'apparaisse.
  `KILLBIT_STUB_BUILD_DEPS=0` reconstruit avec la vraie chaîne, pour 88 Mo.
- Le test Wi-Fi de killbit dépend du micrologiciel de la carte. Les familles
  Intel, Atheros, Broadcom, Marvell et Realtek sont embarquées ;
  `firmware-ti-connectivity` ne l'est pas. Une carte hors de ces familles sera
  rapportée comme non opérationnelle.
