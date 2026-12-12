# killbit-image

Construit une **ISO live amorçable** embarquant l'exécutable
[`killbit`](https://github.com/r3dge/ANS-public/raw/refs/heads/main/killbit),
tous ses prérequis d'exécution et rien d'autre, pour l'écrire sur une clé USB et
effacer de façon sécurisée les supports des PC reconditionnés d'Action Numérique
Solidaire.

L'image est **console seule** : ni serveur graphique, ni gestionnaire de
fenêtres.

**Une seule image est publiée** : `killbit-live.iso`. Au démarrage, un front en
texte plein écran ne demande que l'identifiant du poste, puis lance killbit avec
`--yes`, sans attendre de confirmation.

Il y a eu deux images jusqu'à la `v0.2.0`, l'une guidée et l'autre rendant
simplement un shell. Elles ne différaient que par ce qui s'exécutait sur `tty1`,
pour deux ISO à télécharger et une question de plus à l'atelier. Le shell n'a
pas disparu : il est **dans** cette image, à `Ctrl+Alt+F2`.

## Documentation

| Document | Pour qui |
|---|---|
| [docs/UTILISATION.md](docs/UTILISATION.md) | Les bénévoles : graver la clé, démarrer, lancer un effacement, dépanner |
| [docs/CONSTRUCTION.md](docs/CONSTRUCTION.md) | Qui modifie la chaîne : étapes du build, décisions, pièges, CI |

## Récupérer l'ISO

Chaque construction est **publiée en release** :

- **[`latest`](../../releases/tag/latest)** — prerelease reconstruite à chaque
  push sur `main` ;
- une release versionnée pour chaque tag `v*`.

```bash
sudo dd if=killbit-live.iso of=/dev/sdX bs=4M status=progress conv=fsync
```

Vérifier l'empreinte avant de graver, depuis le dossier de téléchargement :

```bash
sha256sum -c killbit-live.iso.sha256
```

## Au démarrage

Le poste démarre directement sur un front en texte plein écran, en trois
écrans :

1. **la configuration du poste** — modèle, mémoire, supports avec leur nature,
   état du Wi-Fi, et la **licence Windows inscrite dans le firmware**, à
   relever avant qu'il ne soit trop tard ;
2. **l'identifiant**, celui de l'étiquette QRcode : 11 chiffres ;
3. **le récapitulatif**, qui attend une validation.

**Rien ne part tout seul.** Il n'y a pas de décompte : tant que `Effacer
maintenant` n'a pas été choisi, aucun octet n'est écrit, et le bouton par
défaut est `Annuler`. killbit étant appelé avec `--yes`, il ne posera plus
aucune question ensuite, méthode d'effacement comprise (*Purge* par défaut) :
cette validation est la seule de l'image, et c'est pourquoi elle est formelle.
La sortie de killbit est journalisée dans `/var/log/killbit/`.

Si aucun disque n'est visible, le front le dit et ne propose pas d'effacer.
Le menu de fin enchaîne sur le poste suivant, le rapport de configuration, un
shell, l'extinction ou le redémarrage.

### Le rapport de configuration

Avant d'écrire le premier octet, l'image lit la configuration du poste et
l'écrit **en tête du journal du passage** : modèle et numéro de série, une
ligne par **emplacement mémoire** (taille, type, fréquence, et ceux qui sont
libres), une ligne par disque avec sa **nature** (NVMe, SSD SATA, plateaux),
l'état détaillé du Wi-Fi, et la **licence Windows OEM inscrite dans le
firmware** — table ACPI `MSDM`, que l'effacement ne détruit pas, ou marqueur
`SLIC` d'un poste dont la clé n'est que sur son étiquette. Quatre lignes de
résumé s'affichent dans le récapitulatif ; la commande `inventaire` rend le
rapport complet depuis une console.

Ce rapport ne part pas au serveur : celui que killbit envoie est composé par le
binaire, auquel l'image ne peut rien ajouter.

### L'heure du poste

killbit contacte son serveur **en HTTPS avant d'écrire**, et sort en code 1
s'il n'y arrive pas. Une horloge dans le passé fait échouer la vérification du
certificat du serveur : le passage s'arrête sur
`SSL certificate or SSH remote key was not ok` (libcurl 60) sans rien effacer,
et rien à l'écran ne nomme l'heure. C'est la panne vue à l'atelier le
2026-12-12, sur un poste dont l'horloge du firmware avait reculé.

Trois filets depuis, et il en faut trois :

- **au démarrage**, `killbit-horloge.service` relève l'heure jusqu'à la date de
  construction de l'image si elle lui est antérieure. Hors ligne, immédiat. Il
  n'y a aucun risque à reculer une horloge juste : le plancher n'avance jamais
  que vers l'avant ;
- **dès que le réseau répond**, `systemd-timesyncd` donne l'heure juste. C'est
  lui, et lui seul, qui couvre une image vieille de plus de 90 jours — passé ce
  délai, le certificat du serveur a été renouvelé et le plancher le précède ;
- **sur un poste amorcé par le réseau**, le serveur de temps est celui qui a
  servi l'amorçage : l'hôte de `bits_serveur=`, lu sur la ligne du noyau, est
  écrit en tête de `NTP=`, le pool Debian derrière. Sans cela, un réseau PXE
  fermé n'a aucune source d'heure joignable — `0..3.debian.pool.ntp.org` sont
  les seuls serveurs que cette image connaisse, et NetworkManager ne porte pas
  l'option DHCP 42 jusqu'à `timesyncd`.

L'heure et son verdict figurent dans le rapport de configuration, donc sur le
premier écran du front : `Horloge : 2026-12-12 12:34 UTC, synchronisee (NTP)`,
ou `EN RETARD de 3938 j : HTTPS impossible` quand il reste quelque chose à
corriger. Vérifié en machine virtuelle, horloge du firmware réglée sur 2016 :
systemd la remonte d'abord à sa propre époque de compilation (2026-04-13, huit
mois avant le certificat du serveur — insuffisant), le plancher à la date de
construction, puis le NTP à l'heure réelle.

## Reprendre la main en ligne de commande

**`Ctrl+Alt+F2`** bascule sur une console déjà connectée en root. Elle est
démarrée dès l'amorçage et fonctionne **à tout moment**, y compris pendant que
killbit écrit sur les disques : elle ne passe pas par `dialog`, donc rien de ce
que fait le front ne peut la bloquer. `Ctrl+Alt+F3` en donne une seconde.
`Ctrl+Alt+F1` ramène au front, intact — le noyau conserve le contenu de chaque
console.

Ce rappel est écrit dans la bordure basse de **chaque** boîte du front : une
sortie que personne ne connaît n'est pas une sortie.

Deux autres chemins, qui supposent que le front a la main : `Echap` sur l'écran
de saisie, et « Shell » dans le menu de fin de passage. La commande `guide`
ramène au front depuis n'importe quelle console.

La console rend un shell root. La commande `aide` y affiche l'écran d'accueil —
identité de l'image, état réseau, configuration du poste, supports détectés,
commande à lancer —, recalculé au moment où on le demande, et `inventaire` le
rapport de configuration complet :

```
killbit -i <id_du_poste> -u https://actionnumeriquesolidaire.org
```

**Cette commande est pré-chargée dans l'historique du shell**, à **deux**
flèches vers le haut : la première ramène `guide`, le retour au front, qui est
le geste le plus courant. Il ne reste qu'à remplacer `<id_du_poste>` ; l'adresse
de remontée n'a jamais à être retapée, c'était la principale source d'erreur de
saisie. `killbit --check` et `killbit --help` sont également dans l'historique.

Si l'opérateur valide sans remplacer `<id_du_poste>`, le shell refuse la ligne
et rien ne s'exécute : les chevrons sont des caractères spéciaux. C'est un
garde-fou volontaire.

**Lancé ainsi, à la main, killbit conserve ses propres confirmations** :
l'historique ne contient pas `--yes`, c'est l'opérateur qui répond. Le `--yes`
est au front, pas dans l'image.

Le clavier est en disposition française par défaut (`KILLBIT_KEYMAP`), parce que
saisir une URL sur un clavier AZERTY mal configuré est une épreuve.

## Démarrage par le réseau (PXE/NFS)

L'image est aussi déployée par un serveur [BITS](https://github.com/Action-Numerique-Solidaire/bits) :
le poste démarre en PXE et monte sa racine en NFS, sans clé USB. Rien à changer
dans l'image pour cela — mais une chose devait y être ajoutée.

En netboot, c'est **l'initramfs** qui configure la carte réseau, et `live-boot`
la déclare ensuite `manual` dans `/etc/network/interfaces` pour que personne ne
reconfigure la carte qui porte la racine NFS — sinon le système perdrait son
disque en pleine exécution. NetworkManager laisse donc cette carte de côté
(`unmanaged`) et, étant la seule source de DNS de l'image, ne transmet jamais à
`systemd-resolved` le DNS reçu en DHCP. Adresse et route sont là, **plus un
seul nom ne se résout**, et killbit s'arrête sur « Impossible de contacter le
serveur » sans rien effacer et sans que rien ne désigne le DNS. Constaté sur
matériel réel, reproduit en VM.

`killbit-dns-netboot.service` relit le DNS là où l'initramfs l'a écrit
(`/run/net-<carte>.conf`) et le transmet à `resolved`. Il ne touche ni la carte,
ni ses adresses, ni ses routes — rien qui puisse couper la racine NFS. Hors
netboot, il ne fait rien : NetworkManager garde la main.

Mesuré en labo (poste en netboot NFS derrière un `dnsmasq` complet) : sans le
service, `resolved` n'a aucun serveur, **aucune requête n'atteint le serveur**
et `curl` répond « Could not resolve host » ; avec, le nom se résout et HTTPS
rend `200`. `tests/netboot-dns-test.sh` refait ce labo et rend un verdict ;
détail dans [docs/CONSTRUCTION.md](docs/CONSTRUCTION.md).

### L'état du poste remonte à BITS

Depuis la `v0.4.1`, un poste démarré par le réseau **depuis BITS** fait suivre
son avancement à l'onglet « Postes » de son interface web : inventaire,
récapitulatif, effacement support par support, résultat final. Rien à régler —
c'est le menu PXE de BITS qui ajoute `bits_serveur=http://<adresse>` à la ligne
du noyau, et l'image s'en sert. **Sans ce paramètre — clé USB, autre serveur —
rien n'est envoyé.**

Trois garde-fous, parce qu'une remontée d'état ne doit jamais peser sur un
effacement :

- `curl` est borné à 5 secondes, et tous les envois sauf le dernier partent en
  arrière-plan. Un serveur BITS éteint, lent ou qui refuse la requête ne change
  rien à ce que fait killbit ;
- l'adresse lue sur la ligne du noyau doit avoir la forme attendue
  (`http(s)://` et rien d'exotique), sans quoi elle est ignorée ;
- **la progression n'est jamais inventée** : elle n'est envoyée que lorsque
  killbit affiche réellement un pourcentage. Sinon le champ est omis, et BITS
  n'affiche pas de barre plutôt qu'une barre fausse.

`tests/bits-etat-test.sh` vérifie tout cela contre un faux serveur BITS, sans
image ni machine virtuelle, et tourne à chaque passage de la CI.

## Construire localement

```bash
sudo ./build-iso.sh /chemin/killbit-live.iso
```

| Variable | Rôle |
|---|---|
| `KILLBIT_URL` | URL du binaire à embarquer |
| `KILLBIT_SHA256` | Empreinte attendue ; la construction échoue si elle diffère |
| `KILLBIT_REPORT_URL` | Adresse de remontée pré-remplie dans l'historique et l'écran d'accueil |
| `KILLBIT_KEYMAP` | Disposition clavier de la console (défaut `fr`) |
| `KILLBIT_STUB_BUILD_DEPS` | `0` réembarque la vraie chaîne de compilation que killbit réclame, au lieu des paquets vides (voir plus bas) |
| `KILLBIT_WITH_WIFI` | `0` retire micrologiciels Wi-Fi et `wpasupplicant` ; tous les rapports porteront alors « wifi non opérationnel » |
| `KILLBIT_WITH_BROWSER` | `1` réembarque X et firefox, **sans** gestionnaire de fenêtres |
| `KILLBIT_SQUASHFS_COMP` / `_LEVEL` / `_BLOCK` | Compression du squashfs (défaut `zstd`, niveau 18, blocs de 1 Mo). `_LEVEL=15` divise par deux le temps de cette étape, pour 15 Mo de plus : bon pour une image d'essai, pas pour une publication |
| `KILLBIT_RAPIDE` | `1` reprend le chroot tel quel — ni apt, ni purge, ni initramfs, ni chargeurs : **54 s au lieu de 98**. Mode d'itération, pas de publication : l'image porte `construction=rapide` et la CI la refuse |
| `KILLBIT_ISO_WORK` | Répertoire de travail (défaut `/srv/killbit-iso-build`) |
| `KILLBIT_DISTRO` | Suite Debian (défaut `trixie`) |

Pour itérer — une correction dans `overlay/`, une image à essayer tout de
suite :

```bash
sudo KILLBIT_RAPIDE=1 ./build-iso.sh
```

Dépendances de l'hôte : `debootstrap`, `debian-archive-keyring`,
`squashfs-tools`, `xorriso`. Les chargeurs BIOS **et** UEFI sont construits dans
le chroot et leurs artefacts en sont extraits, donc l'hôte n'a besoin ni
d'`isolinux`, ni de `grub-efi-amd64-bin`, ni de `mtools`.

Sur un hôte Ubuntu, `debian-archive-keyring` est indispensable : sans lui
debootstrap refuse l'archive Debian sur une erreur GPG peu explicite. Le script
s'arrête tôt avec la commande qui corrige.

## Ce que contient l'image, et pourquoi

Les prérequis sont déduits du binaire lui-même, pas devinés :

- `readelf -d` → `libcurl.so.4`, `libsodium.so.23`, `libstdc++.so.6`,
  `libgcc_s.so.1` ;
- `strings` → killbit appelle `hdparm`, `nvme`, `smartctl`, `blkdiscard`,
  `lsblk` et `udevadm` ;
- il utilise libcurl vers des points de terminaison HTTPS, d'où le DHCP via
  `systemd-networkd` et `ca-certificates`.

S'y ajoutent l'identification matérielle (`dmidecode`, `pciutils`, `usbutils`,
`lshw`), le strict nécessaire du système live (`linux-image-amd64`,
`systemd-sysv`, `live-boot`, `live-config`), le confort en console (`less`,
`nano`, `kbd`, `console-setup`) et deux commandes de diagnostic réseau,
`ping` (`iputils-ping`) et `nslookup` (`bind9-dnsutils`, qui apporte aussi `dig`
et `host`). Ces deux-là tranchent la question posée par « Impossible de
contacter le serveur » : le réseau répond-il, et le nom se résout-il ? busybox
embarque bien les applets, mais le paquet Debian ne pose aucun lien vers elles :
aucune des deux n'était dans le `PATH`. Coût mesuré : 13 paquets, 8,3 Mo
installés, 2,8 Mo de `.deb`.

S'y ajoutent depuis la `v0.4.0` `rfkill` et `iw` (2 paquets, 431 Kio) : ils ne
réparent aucun Wi-Fi, ils permettent de **constater** sur le poste pourquoi
killbit le déclare non opérationnel — radio bloquée en logiciel ou par
l'interrupteur matériel, `phy` enregistré sans interface réseau. Ils
alimentent la section Wi-Fi du rapport de configuration.

### Les dépendances que killbit réclame lui-même

Le binaire porte sa propre liste `REQUIRED_PACKAGES`, la contrôle au démarrage
avec `dpkg-query -W -f='${Status}'` — donc **au niveau paquet, pas au niveau
binaire** — et propose sinon un `sudo apt install`. Sur une image live, cette
installation est au mieux lente, au pire impossible : les paquets sont donc
embarqués.

| Paquet | Ce que killbit en fait |
|---|---|
| `build-essential`, `g++`, `libsodium-dev`, `libcurl4-openssl-dev` | **rien, jamais** : ce sont ses dépendances de compilation, qu'il contrôle quand même au démarrage. Sans elles il sort en code 1 sans rien effacer. Fournies par des paquets vides, voir ci-dessous |
| `curl`, `hdparm`, `nvme-cli`, `util-linux`, `coreutils`, `smartmontools` | effacement et interrogation des supports |
| `inxi` + `libcpanel-json-xs-perl` | `inxi … --output json` : inventaire matériel du rapport |
| `lm-sensors` | `sensors -u` |
| `upower` | `upower -i` |
| `memtester` | test mémoire |
| `network-manager` | `nmcli dev wifi list` |
| `sudo` | killbit invoque littéralement `sudo apt update` / `sudo apt install` |

C'est aussi pourquoi **NetworkManager est le gestionnaire réseau de l'image** et
non `systemd-networkd` : deux gestionnaires sur les mêmes interfaces se gênent,
et `nmcli` a besoin du sien. `systemd-resolved` reste en place pour le DNS,
combinaison que NetworkManager utilise d'office.

Les quatre premières ont manqué jusqu'au 24 novembre 2026 : la liste avait été
lue dans les chaînes du binaire à partir de sa cinquième entrée. Conséquence
mesurée en VM, image hors ligne : killbit passe en installation automatique
sous `--yes`, l'`apt` échoue faute de dépôt joignable, et **il sort en code 1
sans effacer un seul disque**. Sur un réseau d'atelier, il téléchargeait 117 Mo
à chaque poste.

### Les quatre paquets vides

La vraie chaîne de compilation coûte 89 paquets, 439 Mo installés et 88 Mo
d'ISO. Or **killbit ne compile rien** : c'est un binaire déjà lié. Vérifié dans
ses chaînes plutôt que supposé — `g++` n'y figure qu'une fois, dans la liste
elle-même, `gcc` nulle part ailleurs que dans `.gcc_except_table`, aucun appel à
un compilateur, à `make` ou à un en-tête. Sa bibliothèque sodium est déjà là, en
version d'exécution.

L'image satisfait donc son critère **exactement** : quatre paquets dpkg **sans
aucun fichier**, qui portent ces noms et pour lesquels
`dpkg-query -W -f='${Status}'` répond `install ok installed`. Leur description
dit ce qu'ils sont, pour que personne ne découvre à l'atelier qu'un `g++` de
l'image ne compile pas. `KILLBIT_STUB_BUILD_DEPS=0` réembarque la vraie chaîne
le jour où killbit compilerait quelque chose.

La CI vérifie les deux côtés : le critère de killbit passe sur les seize
paquets, et `g++`, `cc`, `make` sont **absents** du système de fichiers.

La CI applique le même critère que killbit sur chacun de ces paquets : une
dépendance qui disparaîtrait ferait échouer la construction, pas l'atelier.

L'URL et l'empreinte du binaire embarqué sont écrites dans
`/etc/killbit-image-release`, pour savoir exactement ce qui a été gravé.

Les paquets sont installés **sans recommandations**.

## Résultat mesuré

| | Image d'origine | Après minimisation | + Wi-Fi | + chaîne de compilation (`v0.2.0`) | `v0.3.0` | `v0.3.1` | `v0.5.0` | **Aujourd'hui (`main`)** |
|---|---|---|---|---|---|---|---|---|
| ISO publiée | 522 Mo | 233 Mo | 338 Mo | 426 Mo | 320 Mo | 323 Mo | 323 Mo | **324 Mo** |
| Système embarqué sur disque | — | 450 Mo | 690 Mo | 1 129 Mo | 690 Mo | 698 Mo | 699 Mo | 699 Mo |
| Paquets installés dans l'image | — | 209 | 221 | 310 | 225 | 238 | 240 | 240 |
| Construction à froid | — | 184 s | 225 s | — | 212 s | — | — | — |
| Construction sur chroot réutilisé | — | — | — | — | — | 155 s | 155 s | **98 s** |
| Construction rapide (`KILLBIT_RAPIDE=1`) | — | — | — | — | — | — | — | **54 s** |
| Amorçage jusqu'au marqueur | — | ~6 s | ~5,5 s | — | ~5,5 s de temps noyau | ~5,5 s | ~5,5 s | ~5,5 s |

Les 3 Mio pris entre la `v0.3.0` et la `v0.3.1` sont `ping` et `nslookup`
(13 paquets, 8,3 Mo installés) : le prix de pouvoir poser un diagnostic réseau
depuis le poste lui-même. La `v0.4.0` ajoute `rfkill` et `iw` (2 paquets,
431 Kio) et le rapport de configuration, qui ne coûte que son script : l'ISO
ne bouge pas.

Le mégaoctet pris depuis la `v0.5.0` est le niveau de compression du squashfs,
passé de 22 à 18 : **23 secondes de construction en moins pour 0,3 Mo**, le
niveau 22 ne rendant rien (tableau complet dans
[docs/CONSTRUCTION.md](docs/CONSTRUCTION.md)). Les 57 s reprises sur la
construction viennent de là et de l'initramfs, qui était régénéré quatre fois
par construction — une seule compte. Il en reste deux à froid (l'installation
du noyau en impose une) et une seule sur un chroot réutilisé.

Les 106 Mo repris entre les deux dernières colonnes viennent de deux endroits,
chacun mesuré sur le même chroot :

- **88 Mo** : les quatre dépendances de compilation, remplacées par des paquets
  vides (voir plus haut). C'est l'essentiel du gain ;
- **18 Mo** : la taille de bloc du squashfs, passée de 128 Kio à 1 Mio.

| Réglage du squashfs | Taille | Durée |
|---|---|---|
| `zstd` 19, blocs de 128 Kio *(ancien réglage)* | 281,4 Mo | 59 s |
| `zstd` 22, blocs de 128 Kio | 281,4 Mo | 74 s |
| **`zstd` 22, blocs de 1 Mio** *(retenu)* | **263,3 Mo** | 57 s |
| `xz`, blocs de 1 Mio | 249,0 Mo | 50 s |

Le **niveau** de compression ne change rien ici — 16 Kio d'écart entre 19 et
22 — alors que la **taille de bloc** reprend 18 Mo, et sans coûter de temps :
moins de blocs à compresser. `xz` reprendrait encore 14 Mo, mais il décompresse
plusieurs fois plus lentement, à chaque démarrage de chaque poste : le réglage
reste `zstd`, `KILLBIT_SQUASHFS_COMP=xz` est à une variable d'environnement.

Ce qui reste dans l'image, par ordre de poids : les micrologiciels 266 Mo, les
modules du noyau 107 Mo, les bibliothèques 107 Mo, le noyau et l'initramfs
52 Mo. L'initramfs seul pèse 40 Mo dans l'ISO, dont 32 Mo de modules et 13 Mo
de base matérielle `udev` : c'est le prix d'un `MODULES=most` qui doit démarrer
sur un parc inconnu.

Les 105 Mo pris par le Wi-Fi ne sont pas un confort : killbit **mesure** le
Wi-Fi de chaque portable et remonte le résultat au serveur. Sans eux, tous les
rapports portaient une panne Wi-Fi qui n'existait pas.

Toutes ces tailles d'ISO sont mesurées sur les images elles-mêmes. Les 727 Mo
cités plus bas viennent d'une simulation d'installation (`apt-get install -s`)
dans une base Debian 13 : c'est ce qui a servi à décider quoi retirer, avant
toute construction.

## Ce que l'image ne contient délibérément pas

Chaque retrait est chiffré, et la CI vérifie qu'il ne revient pas par accident.

| Retiré | Gain | Pourquoi |
|---|---|---|
| X, `openbox`, `xterm`, `firefox-esr` | **727 Mo installés** | killbit ne sert aucune page d'état locale pour l'instant : c'étaient les deux tiers du poids de l'image pour une fonction qui n'avait rien à afficher. `KILLBIT_WITH_BROWSER=1` les réembarque, sans gestionnaire de fenêtres, le jour où cette page existera. |
| `isolinux`, `syslinux-common`, `grub-*`, `mtools`, `dosfstools` | **37 Mo** | Servent à fabriquer l'image ; leurs artefacts sont extraits du chroot, puis les paquets sont purgés avant le squashfs. |
| `/usr/share/doc`, `man`, `info`, locales hors français | ~50 Mo | Personne ne lit les pages de manuel d'un outil d'effacement hors ligne. |
| Micrologiciels GPU | des centaines de Mo | Outil sans interface 3D. |
| La chaîne de compilation que killbit réclame | **88 Mo d'ISO**, 439 Mo installés, 89 paquets | Quatre paquets dpkg vides satisfont son contrôle, et il ne compile rien. `KILLBIT_STUB_BUILD_DEPS=0` les remplace par les vrais. |

Les micrologiciels **Wi-Fi** ont fait partie de cette liste, et n'y sont plus.
Le raisonnement — « l'image ne sait pas saisir un SSID, donc le micrologiciel ne
peut servir à rien » — ignorait que killbit lance `nmcli dev wifi list` sur tout
poste où `upower` voit une batterie, et remonte le résultat sous `"Type":"Wifi"`.
Ce n'était pas un confort réseau mais une **mesure matérielle du poste traité**,
et elle était fausse à chaque passage. Coût du correctif : +105 Mo d'ISO.

## Pourquoi Debian 13, et pas Ubuntu

Deux raisons vérifiées, pas supposées :

1. **killbit exige `GLIBC_2.38`** (symboles versionnés du binaire). Debian 13
   fournit la 2.41. Une base Ubuntu 22.04, en 2.35, ne le lancerait pas.
2. Debian permet de choisir les micrologiciels un par un, au lieu d'un
   méta-paquet qui tire tout. C'est ce qui rend possible d'embarquer le réseau
   filaire et d'écarter le reste.

Accessoirement, en mode navigateur : sur **Ubuntu 24.04, firefox et chromium ne
sont que des paquets de transition vers des snaps**, inutilisables dans un
debootstrap sans snapd. Debian fournit de vrais `.deb`.

## Limites connues

- **Secure Boot doit être désactivé** dans le firmware : le chargeur UEFI n'est
  pas signé. Le support de `shim-signed` est possible mais non implémenté.
- **L'image lance `killbit --yes`** : une fois le récapitulatif validé, il n'y
  a plus aucune question, ni méthode d'effacement à choisir, ni confirmation
  avant écriture. Le garde-fou tient donc entier dans cette validation — et
  dans le fait qu'elle est explicite, sans décompte, bouton par défaut sur
  `Annuler`. Ce qu'elle ne peut pas rattraper : un identifiant **juste** saisi
  sur le **mauvais poste** efface le mauvais poste. Pour un passage avec les
  confirmations de killbit, `Ctrl+Alt+F2` puis la commande de l'historique,
  sans `--yes`.
- **Les quatre dépendances de compilation sont des paquets vides.** Le critère
  de killbit est satisfait, sa fonction ne l'est pas : rien dans l'image ne
  compile. C'est sans conséquence aujourd'hui — il n'appelle aucun compilateur —
  mais une version de killbit qui compilerait quelque chose échouerait là où un
  message d'absence de paquet n'apparaîtra pas. `KILLBIT_STUB_BUILD_DEPS=0`
  reconstruit avec la vraie chaîne, pour 88 Mo d'ISO.
- **Les micrologiciels Wi-Fi embarqués couvrent Intel, Atheros, Broadcom,
  Marvell et Realtek.** Une carte hors de ces familles sera rapportée comme non
  opérationnelle par killbit. `firmware-ti-connectivity` n'est pas embarqué :
  wl12xx équipe des cartes embarquées, pas les portables d'un parc de réemploi.
- La connexion Wi-Fi elle-même n'est pas automatisée : l'image obtient son
  adresse par DHCP sur le réseau filaire. Pour le Wi-Fi, `nmcli dev wifi connect
  <SSID> password <mot_de_passe>` depuis un shell.
- **Sans réseau, killbit n'efface rien.** Il contacte son serveur avant
  d'écrire : s'il ne l'atteint pas, il s'arrête sur « Impossible de contacter
  le serveur » et rend le code 1, sans toucher aux disques. Mesuré en VM
  isolée. Ce n'est pas un choix de l'image, c'est le comportement du binaire —
  mais l'écran d'accueil et le front le disent désormais au lieu d'annoncer
  seulement un rapport perdu.
- L'URL par défaut du binaire pointe sur `refs/heads/main`, donc il peut changer
  sans préavis. Renseigner `KILLBIT_SHA256` pour figer une version.

## Intégration continue

`.github/workflows/build-iso.yml` construit l'image sur `ubuntu-24.04` : à
chaque push sur `main`, sur chaque PR et à la demande. Avant publication, le
workflow vérifie que :

- le catalogue El Torito contient **une entrée BIOS et une entrée UEFI** ;
- le `.sha256` publié est au nom nu et se vérifie réellement ;
- le squashfs contient `killbit`, ses outils, les trois bibliothèques attendues,
  le front de l'opérateur, **l'historique pré-rempli avec la commande
  d'effacement**, `ping` et `nslookup` pour le diagnostic réseau, et de quoi
  faire aboutir le test Wi-Fi de killbit ;
- les composants retirés sont bien **absents** — X, openbox, xterm, firefox et
  les outils de fabrication. Sans ce contrôle, la minimisation se déferait au
  premier ajout de paquet distrait ;
- le service qui donne son DNS à un poste **démarré par le réseau** est présent,
  activé, et toujours conditionné à `/run/net-*.conf` ;
- **les sorties de secours existent** : `getty@tty2` et `getty@tty3` activées,
  autologin root dans leur réglage, et le rappel `Ctrl+Alt+F2` présent dans le
  front. Une console de secours qui demanderait un mot de passe serait
  infranchissable — root n'en a pas dans cette image ;
- **la chaîne de compilation n'est pas revenue** : `g++`, `cc` et `make` absents
  du système de fichiers, alors que le critère de killbit passe sur les seize
  paquets. Si un binaire de compilation réapparaît, c'est qu'un paquet vide a
  été remplacé par le vrai, et l'ISO a repris 88 Mo sans que personne l'ait
  demandé ;
- les images **démarrent réellement**, en BIOS et en UEFI, dans QEMU. L'UEFI a
  son test d'amorçage ; le BIOS est couvert par le test du front, qui démarre
  la même ISO sous SeaBIOS et attend le même marqueur avant d'aller plus loin.
  Les deux machines virtuelles tournent **en parallèle** — le runner n'a pas
  KVM, et quatre vCPU n'en font pas tourner une troisième gratuitement ;
- le **front ncurses s'affiche, réagit, et ne part PAS tout seul** : le test
  attend que l'écran devienne bleu — `dialog` peint le fond, une console en
  texte jamais —, traverse l'écran de configuration, tape un identifiant au
  clavier du poste via le moniteur QEMU, vérifie que l'écran change à chaque
  fois, puis **ne frappe plus rien pendant 25 secondes** et vérifie que le
  récapitulatif est **toujours là** : c'est la promesse de l'image depuis
  qu'il n'y a plus de décompte. Il valide alors `Effacer maintenant` et
  vérifie que le bleu quitte l'écran, parce que killbit prend la console. Un
  front qui partirait seul, comme un front qui ne partirait jamais, échoue.
  La machine virtuelle est coupée aussitôt, isolée du réseau (`restrict=on`)
  et n'a qu'un fichier creux temporaire comme disque ;
- la **sortie de secours fonctionne vraiment** : le test envoie `Ctrl+Alt+F2` au
  clavier du poste, vérifie que le bleu quitte l'écran, et que l'invite de
  l'image y est — elle écrit `killbit` en **rouge vif**, ce qui ne peut
  apparaître que si l'autologin a abouti et que `.bashrc` a été lu. Une invite
  de connexion serait blanche sur noir. Puis `Ctrl+Alt+F1` doit ramener le
  front. Tout cela sans OCR, en comptant des pixels.

Ces garde-fous existent parce qu'une ISO peut se construire sans erreur tout en
étant inutilisable : amorçable en BIOS seul, amputée d'une dépendance, ou prise
de panique au démarrage faute de `/sbin/init`.
