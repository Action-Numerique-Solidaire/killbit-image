# Utiliser l'image killbit

Guide destiné aux bénévoles qui effacent les supports des PC reconditionnés.

---

## 1. L'image

Une seule image est publiée : **`killbit-live.iso`**. Au démarrage, elle ouvre
un front en texte plein écran, en trois écrans : la **configuration du poste**,
la saisie de **l'identifiant**, puis un **récapitulatif à valider**.

> **Rien ne part tout seul.** L'image lance killbit avec `--yes` — killbit ne
> pose donc plus aucune question de son côté —, et c'est précisément pour cela
> que le front en pose une, une seule : sur le récapitulatif, tant que
> `Effacer maintenant` n'a pas été choisi, **aucun octet n'est écrit**. Le
> bouton par défaut est `Annuler` : une touche frappée par réflexe n'efface
> rien.

Il y a eu deux images jusqu'à la `v0.2.0` : celle-ci, et une autre qui rendait
simplement un shell. La seconde a disparu parce que le shell est **dans** cette
image : `Ctrl+Alt+F2` à tout moment (voir §6).

## 2. Récupérer l'image

Deux sources, au choix :

- la release **`latest`** du dépôt, reconstruite à chaque modification ;
- une release versionnée `vX.Y.Z`, si vous voulez une version figée.

Chaque image est accompagnée de son empreinte :

| Fichier | Rôle |
|---|---|
| `killbit-live.iso` | l'image à écrire sur la clé |
| `killbit-live.iso.sha256` | l'empreinte, pour vérifier le téléchargement |

### Vérifier l'image avant de graver

Depuis le dossier où se trouvent l'ISO et son empreinte :

```bash
sha256sum -c killbit-live.iso.sha256
```

La réponse doit être `killbit-live.iso: Réussi`. Si elle ne l'est pas, le
téléchargement est corrompu : recommencez, ne gravez pas.

---

## 3. Écrire sur une clé USB

> **Attention** : `dd` écrase la cible sans rien demander. Vérifiez deux fois le
> nom du périphérique — une erreur ici efface votre propre disque.

Identifier la clé :

```bash
lsblk -d -o NAME,SIZE,MODEL,TRAN
```

La clé est typiquement `/dev/sdb` avec `TRAN=usb`. Écrire :

```bash
sudo dd if=killbit-live.iso of=/dev/sdX bs=4M status=progress conv=fsync
```

Remplacez `/dev/sdX` par le périphérique **entier** (`/dev/sdb`), jamais une
partition (`/dev/sdb1`).

L'image est hybride : la même clé démarre en BIOS hérité comme en UEFI.

---

## 4. Démarrer le PC à effacer

1. Branchez la clé et allumez la machine.
2. Ouvrez le menu de démarrage — souvent `F12`, parfois `F9`, `F11`, `Échap`
   ou `F2` selon le constructeur.
3. **Désactivez le Secure Boot** dans le firmware si la clé n'apparaît pas ou
   refuse de démarrer. Le chargeur de cette image n'est pas signé : c'est la
   cause la plus fréquente d'un échec de démarrage.
4. Choisissez la clé USB.

Au démarrage, la machine ouvre automatiquement une **console texte** et vous
connecte sans mot de passe, puis enchaîne sur le front. Il n'y a ni bureau ni
fenêtres : l'image ne contient pas de serveur graphique, ce qui la rend beaucoup
plus légère et plus rapide à démarrer.

---

## 5. Le front : un identifiant, et c'est tout

Rien à taper au clavier sauf l'identifiant. Le poste démarre directement sur
l'écran de saisie.

**1. Configuration du poste.** Le premier écran montre ce qu'il y a **dans** la
machine, avant qu'on vous demande quoi que ce soit : modèle et numéro de série,
mémoire, état du Wi-Fi, supports détectés avec leur nature, et la **licence
Windows inscrite dans le firmware**.

> **Relevez la licence maintenant.** C'est le seul moment. Sur un poste
> d'avant Windows 8, elle n'existe que sur l'étiquette collée — qui s'efface,
> se décolle, ou part avec la coque. Voir [La licence Windows](#la-licence-windows)
> plus bas pour les trois réponses possibles.

`Detail` ouvre le rapport complet (mémoire emplacement par emplacement,
partitions Windows trouvées, journal du noyau pour le Wi-Fi). `Continuer`
passe à la suite ; `Quitter` ou `Echap` rendent la main en ligne de commande.

**2. Identifiant du poste.** Saisissez l'identifiant qui figure sur
l'**étiquette QRcode** — 11 chiffres, sans aucune lettre, par exemple
`21062200075` —, puis `Valider`. L'écran
rappelle l'adresse de remontée et l'état du réseau.

Le clavier est en disposition **française** : les chiffres s'obtiennent avec
`Maj`, comme sur le clavier du portable que vous traitez.

Si l'identifiant ne ressemble pas au format attendu, le front le signale et
propose de corriger — il ne refuse pas, car d'autres formats existent, mais une
faute de frappe rattacherait le rapport au mauvais poste et ne se verrait
qu'après l'effacement.

Le bouton `Aide` réaffiche l'écran d'explication. `Echap` quitte le front et
donne la main en ligne de commande.

**3. Récapitulatif, et validation.** Le front affiche l'identifiant saisi, la
configuration du poste en résumé — modèle, mémoire, licence Windows, état du
Wi-Fi —, le serveur de remontée, l'adresse réseau obtenue et **la liste des
disques qui vont être effacés**, avec taille, nature (NVMe, SSD, plateaux),
modèle et numéro de série. Relisez-le : c'est la dernière fois que ces
informations sont lisibles sur ce poste.

> **Cet écran attend votre validation, et attendra aussi longtemps qu'il
> faudra.** Il n'y a pas de décompte : rien ne démarre tant que `Effacer
> maintenant` n'a pas été choisi. Le curseur est sur `Annuler` ; il faut aller
> chercher `Effacer maintenant` (flèche gauche) puis valider. `Echap` ou
> `Annuler` reviennent au poste suivant sans rien effacer.
>
> Une fois lancé, en revanche, **plus rien ne l'interrompt** : killbit est
> appelé avec `--yes` et ne redemandera rien, ni pour la méthode d'effacement
> — *Purge* par défaut — ni avant d'écrire.

**4. Effacement.** L'écran passe en texte brut : c'est killbit qui parle. Sa
sortie est journalisée dans `/var/log/killbit/<identifiant>-<date>.log`.

**5. Poste suivant.** À la fin, un menu propose de traiter un autre poste, de
revoir la configuration du poste, de réafficher l'aide, d'éteindre ou de
redémarrer.

### Le rapport de configuration

L'image lit la configuration du poste **avant** d'effacer quoi que ce soit.
Depuis la `v0.5.0` elle en fait le **premier écran**, avant même la saisie de
l'identifiant ; son résumé est rappelé sur le récapitulatif, et sa version
complète est écrite **en tête du journal du passage**
(`/var/log/killbit/<identifiant>-<date>.log`), juste avant la sortie de
killbit. La commande `inventaire`, depuis une console, la rend à n'importe
quel moment.

Il contient :

| Rubrique | Ce qu'on y lit |
|---|---|
| Poste | modèle, numéro de série, châssis, BIOS, carte mère, processeur |
| Mémoire | une ligne par **emplacement** : taille, type, format, fréquence, fabricant, référence, puis le total et le nombre d'emplacements **libres** |
| Disques | une ligne par support : nom, taille, **nature** (NVMe SSD, SSD SATA, HDD SATA, eMMC…), modèle, numéro de série |
| Licence Windows | la clé OEM inscrite dans le firmware, ou le motif pour lequel il n'y en a pas (voir ci-dessous) |
| Wi-Fi | le verdict que killbit va remonter, les cartes vues par le noyau, `rfkill`, `nmcli`, `iw`, et les lignes du journal du noyau sur les pilotes sans fil |
| Réseau | les adresses IP obtenues |

### Sur un poste démarré par le réseau depuis BITS

Depuis la `v0.4.1`, l'avancement du poste s'affiche tout seul dans l'onglet
« Postes » de l'interface web de BITS : récapitulatif, inventaire, effacement
support par support, puis le résultat. **Rien à faire** — c'est le menu PXE de
BITS qui indique à l'image où envoyer. Sur une clé USB, rien n'est envoyé.

Si le serveur BITS ne répond pas, **l'effacement se poursuit normalement** :
la remontée est bornée à 5 secondes par envoi et ne peut ni l'interrompre ni le
ralentir. Un poste absent de l'onglet « Postes » n'est donc pas un poste dont
l'effacement a échoué : c'est le journal du passage, sur le poste, qui fait foi.

### La licence Windows

Depuis Windows 8, un poste vendu avec Windows porte sa clé **dans le
firmware**, dans une table ACPI nommée `MSDM`. Elle n'est pas sur le disque :
**l'effacement ne la détruit pas**, et elle se relit sur le poste réinstallé.
Le rapport l'affiche telle quelle, au format `XXXXX-XXXXX-XXXXX-XXXXX-XXXXX`.

Trois réponses possibles :

- **`licence OEM dans le firmware (MSDM)`** suivie de la clé : rien à faire,
  elle survivra au reconditionnement.
- **`marqueur OEM SLIC`** : poste de l'époque Windows 7 ou antérieure. Le
  firmware atteste que le poste a été vendu avec Windows mais **ne contient
  aucune clé** — celle-ci est sur l'**étiquette collée** au poste. Relevez-la
  avant de le reconditionner : une étiquette s'efface, se décolle, ou part
  avec la coque.
- **`aucune licence dans le firmware`** : poste assemblé, licence en volume,
  ou machine qui n'a jamais eu de Windows OEM.

Le rapport indique aussi, séparément, si des **partitions Windows** (NTFS ou
BitLocker) sont présentes sur les disques — un poste peut porter une licence
firmware sans Windows installé, et l'inverse.

> Cette lecture ne part **pas** dans le rapport envoyé au serveur :
> celui-ci est composé par le binaire killbit, auquel l'image ne peut rien
> ajouter. Le rapport de configuration vit dans le journal du poste et à
> l'écran.

Si aucun disque n'est détecté, le front le dit et ne propose pas d'effacer :
le contrôleur est probablement en mode RAID dans le firmware du poste, à
basculer en AHCI.

---

## 6. Reprendre la main en ligne de commande

**`Ctrl+Alt+F2`.** Vous arrivez sur une console déjà connectée en root, sans
mot de passe à chercher. Elle fonctionne **à tout moment**, y compris pendant
que killbit écrit sur les disques : elle ne dépend pas du front.
`Ctrl+Alt+F3` en donne une seconde, `Ctrl+Alt+F1` ramène au front — intact,
l'écran de chaque console est conservé.

Ce rappel est écrit en bas de **chaque** fenêtre du front.

Deux autres chemins, quand le front a la main : `Echap` sur l'écran de saisie,
et `Shell` dans le menu de fin de passage. Depuis n'importe quelle console, la
commande `guide` ramène au front.

La console rend un shell root, avec l'invite `killbit:~#`. La commande `aide` y
affiche l'écran d'accueil — identité de l'image, état réseau, supports détectés,
commande à lancer — recalculé au moment où on le demande, et non figé à
l'amorçage.

### Effacer à la main, avec les questions de killbit

**Appuyez deux fois sur la flèche HAUT.** La commande est dans l'historique du
shell, adresse de remontée comprise :

```
killbit -i <id_du_poste> -u https://actionnumeriquesolidaire.org
```

Remplacez `<id_du_poste>` par l'identifiant serveur de la machine, celui qui
figure sur son **étiquette QRcode** (11 chiffres, sans lettre, par exemple
`21062200075`), puis validez.
Vous n'avez donc jamais à retaper l'adresse, qui est la source d'erreur la plus
fréquente.

> La **première** flèche HAUT ramène `guide`, le retour au front : c'est le
> geste le plus courant. La commande d'effacement est juste derrière.

> Si vous validez **sans** remplacer `<id_du_poste>`, le shell refuse la ligne
> et rien ne s'exécute : les chevrons sont des caractères spéciaux. C'est un
> garde-fou volontaire, pas une panne. Corrigez et relancez.

**Lancée ainsi, la commande ne contient pas `--yes`** : killbit pose donc ses
propres questions, dont le choix de la méthode (*Purge* ou *Clear*, selon NIST
SP 800-88 Rev. 2 et IEEE Std 2883-2022). C'est le passage à utiliser quand on
veut relire chaque étape plutôt qu'enchaîner les postes.

### Autres commandes utiles

| Commande | Effet |
|---|---|
| `guide` | revient au front guidé |
| `aide` | réaffiche l'écran d'aide |
| `inventaire` | rapport de configuration complet : mémoire, disques, licence Windows, Wi-Fi |
| `killbit --check` | contrôle et remonte l'état **sans rien effacer** |
| `killbit --help` | liste complète des options |
| `killbit -e <id>` | identifiant personnalisé au lieu de l'identifiant ANS |
| `killbit -u <url>` | pointer vers un autre serveur de collecte |

---

## 7. En cas de problème

| Symptôme | Piste |
|---|---|
| La clé n'apparaît pas au menu de démarrage | Secure Boot actif, ou clé écrite sur une partition au lieu du disque entier |
| L'écran reste noir après le choix de la clé | Matériel très ancien : essayez le mode BIOS hérité (CSM) dans le firmware |
| `AUCUNE adresse IP` | Câble Ethernet débranché, ou pas de DHCP. Pour le Wi-Fi : `nmcli dev wifi connect <SSID> password <mot_de_passe>` depuis un shell. **Tant qu'il n'y a pas de réseau, killbit refuse d'effacer** |
| `Impossible de contacter le serveur` | killbit joint son serveur avant d'écrire. Rien n'a été effacé : rétablissez le réseau et recommencez le poste. Pour savoir où ça coince, depuis `Ctrl+Alt+F2` : `ping 1.1.1.1` répond ⇒ le réseau est là, et c'est le DNS ; `nslookup actionnumeriquesolidaire.org` répond ⇒ le DNS est là, et c'est la sortie HTTPS |
| `Impossible de contacter le serveur` **sur un poste démarré par le réseau (PXE)** | Le poste a bien une adresse mais ne résout aucun nom. L'image le corrige d'elle-même depuis la `v0.3.1` (service `killbit-dns-netboot`). Sur une image plus ancienne : `Ctrl+Alt+F2`, puis `resolvectl dns <carte> <ip_du_serveur_dns>` (la carte et le DNS sont dans `/run/net-*.conf`), et reprendre le poste |
| Un disque n'apparaît pas dans la liste | Contrôleur en mode RAID dans le firmware : basculez-le en AHCI |
| killbit refuse d'effacer un disque | Lisez le message : un disque gelé par le firmware (`frozen`) demande un cycle de veille/réveil |
| `SSL certificate or SSH remote key was not ok`, et killbit sort en code 1 | L'heure du poste. Voir la section dédiée après ce tableau : rien n'a été effacé, et deux commandes suffisent à le débloquer |
| killbit rapporte un Wi-Fi non opérationnel | Voir la section dédiée juste après ce tableau : le rapport de configuration donne la réponse sur le poste même |
| L'effacement est parti alors que vous relisiez l'écran | Ne peut plus arriver depuis la `v0.5.0` : il n'y a plus de décompte, le récapitulatif attend `Effacer maintenant`. Sur une image antérieure, le décompte de 8 secondes partait seul |

### `SSL certificate ... was not ok` : l'heure du poste

**Ce que dit le message.** C'est le texte que libcurl rend pour son erreur 60 :
la vérification du certificat du serveur a échoué. killbit joint son serveur
**avant** d'écrire, donc le passage s'arrête là, en code 1, **sans avoir
effacé quoi que ce soit**.

**La cause, dans l'immense majorité des cas : l'horloge du poste est dans le
passé.** Le certificat du serveur a été émis à une date donnée ; une machine
qui se croit en 2016 le voit comme *pas encore valide* et refuse la connexion.
Sur un poste à reconditionner, la pile CMOS est morte ou le firmware a été
remis à zéro : l'heure fausse est la règle, pas l'exception.

**Vérifier, depuis `Ctrl+Alt+F2` :**

```
date -u
curl -v https://actionnumeriquesolidaire.org 2>&1 | grep -i certificate
```

- la date est fausse ⇒ c'est bien l'horloge ;
- la date est juste et le message dit `unable to get local issuer
  certificate` ⇒ ce n'est pas l'horloge, mais un équipement du réseau qui
  intercepte le HTTPS. À signaler, l'image n'y peut rien.

**Débloquer le poste :**

```
date -s "2026-12-12 15:00"
guide
```

et reprendre le passage. Rien n'a été effacé, il n'y a rien à rattraper.

**Depuis la `v0.5.2`, cela ne devrait plus se produire** : l'image relève
elle-même l'heure au démarrage jusqu'à sa date de construction, puis la
synchronise par NTP dès que le réseau répond. La ligne `Horloge` du premier
écran dit où on en est :

| Ligne affichée | Ce que ça veut dire |
|---|---|
| `2026-12-12 12:34 UTC, synchronisee (NTP)` | L'heure est juste, rien à faire |
| `2026-12-12 12:29 UTC, plancher de l image` | Le NTP n'a pas (encore) répondu ; l'heure est celle de la construction de l'image. Suffisant tant que l'image a moins de 90 jours |
| `EN RETARD de 3938 j : HTTPS impossible` | Le plancher n'a pas fonctionné — image antérieure à la `v0.5.2`, ou date de construction illisible. Régler l'heure à la main |
| `EN AVANCE de 26317 j : HTTPS impossible` | Horloge très en avance (pile morte, firmware remis à zéro). Régler l'heure à la main : rien ne peut la reculer automatiquement |

**Sur un poste démarré par le réseau**, depuis la `v0.5.3`, l'heure est demandée
au serveur BITS lui-même — celui de `bits_serveur=`, le pool Debian derrière.
C'est ce qui permet au NTP de fonctionner sur un réseau fermé, sans sortie
Internet. Pour voir d'où vient l'heure d'un poste :

```
inventaire --horloge
timedatectl show-timesync --property=ServerName --value
```

### Un Wi-Fi rapporté non opérationnel

**Comment killbit le décide.** Sur un poste qu'il voit comme un portable (il
cherche une batterie avec `upower`), il lance `nmcli dev wifi list` et
**conclut « non opérationnel » si cette commande ne rend rien**. Mesuré en
machine virtuelle : la sortie n'est vide que s'il n'existe **aucune interface
sans fil**. Dès qu'une carte est là, `nmcli` imprime son en-tête de colonnes —
radio éteinte, carte non gérée par NetworkManager, radio bloquée par `rfkill` :
dans les trois cas, killbit la déclare fonctionnelle.

Autrement dit, le verdict « non opérationnel » signifie **le noyau n'a aucune
interface sans fil**, pas « la carte marche mal ».

**Ce qu'il faut regarder**, depuis `Ctrl+Alt+F2`, sur le poste concerné :

```
inventaire
```

La section *Wi-Fi* du rapport répond dans l'ordre :

1. `controleurs reseau vus par le bus PCI` — la carte est-elle seulement
   **vue** ? Si `lspci` ne la montre pas, elle est désactivée dans le firmware
   du poste (ou absente) : rien, côté image, ne peut y changer quelque chose.
2. `Kernel driver in use` sur cette ligne — un pilote s'est-il attaché ? Vide
   signifie pilote absent ou refus d'initialisation.
3. `journal du noyau` — les lignes `iwlwifi`, `ath10k`, `firmware` disent si le
   micrologiciel a été refusé ou n'a pas été trouvé.
4. `rfkill` — une radio bloquée **en logiciel** se débloque par
   `rfkill unblock wifi` ; bloquée **en matériel** (`Hard blocked: yes`), c'est
   l'interrupteur ou le raccourci clavier du poste, à rétablir sur place.
5. `iw dev` — un `phy#` enregistré **sans** interface réseau : le pilote est
   chargé mais l'interface n'a pas été créée.

Si la carte est bien vue et que le journal du noyau mentionne un micrologiciel
manquant, **signalez-le avec ces lignes** : les micrologiciels Wi-Fi sont
embarqués depuis la `v0.2.0` (Intel, Atheros, Broadcom, Marvell), et un
micrologiciel qui manque pour un modèle du parc est un défaut de l'image, à
corriger dans l'image.

Pour un diagnostic plus poussé, `Ctrl+Alt+F2` et `Ctrl+Alt+F3` donnent deux
consoles déjà connectées en root, et tous les outils habituels sont présents :
`lsblk`, `smartctl`, `hdparm`, `nvme`, `dmidecode`, `lshw`, pour le réseau
`ip`, `nmcli`, et — depuis la `v0.3.1` — `ping`, `nslookup`, `dig` et `host`,
et — depuis la `v0.4.0` — `rfkill` et `iw` pour le sans-fil.
La commande `aide` réaffiche l'écran d'aide, `guide` ramène au front,
`inventaire` rend le rapport de configuration, dont la section *Horloge*.

> Les consoles `F4` à `F6` existent aussi, mais elles demandent une connexion
> que personne ne peut franchir : le compte root de l'image n'a pas de mot de
> passe. Utilisez `F2` ou `F3`, qui sont préparées pour cela.

Le clavier est en disposition **française** par défaut.

Toutes les dépendances que killbit réclame sont déjà dans l'image : il ne doit
jamais vous proposer d'en installer. S'il le fait, signalez-le — l'image a un
défaut, et sur un poste hors ligne cette installation ne peut pas aboutir.
