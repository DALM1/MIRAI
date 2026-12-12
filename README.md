# MIRAI

**MIRAI** — *An operating system for the next layer of computing.*

Système d'exploitation modulaire dérivé de FreeBSD, orienté développement,
cybersécurité, résilience et systèmes embarqués.

Direction artistique : *Serial Experiments Lain* (le Wired) × *Evangelion / NERV*
(instrumentation, supervision, alertes lisibles).

## Décisions fondatrices

| Sujet | Décision |
| --- | --- |
| Nom de projet | **MIRAI** (`OS` réservé au branding produit) |
| Licence | **BSD-2-Clause** |
| Base système | **FreeBSD 15.1-RELEASE** (releng/15.1) |
| Architecture de référence | **aarch64** (dev natif), x86_64 cible secondaire |
| Hyperviseur de dev | QEMU + accélération HVF (Apple Silicon) |
| Stockage | ZFS (boot environments pour les snapshots) |

Détails et justification : [DECISIONS.md](documentation/decisions/DECISIONS.md).

## Principes d'architecture

1. Ne pas réécrire ce qui fonctionne déjà sans raison technique.
2. Garder le fork aussi proche que possible de l'amont (`releng/15.1`).
3. Séparer strictement les composants privilégiés, les services et le graphique.
4. BEAM/OTP supervise et orchestre, **ne remplace pas le kernel**.
5. Rien de temps-réel critique dans la BEAM standard.
6. Défense en profondeur : isolation, moindre privilège, intégrité, journaux séparés.
7. Tester d'abord en VM et en environnement simulé.
8. Un redémarrage ou un rollback n'est **jamais** une preuve de non-compromission.

## Arborescence

```
mirai/
├── documentation/     architecture, roadmap, décisions (ADR)
├── kernel/            KERNCONF, patches, modules loadables
├── system/            boot, services, security, recovery
├── runtime/           beam (OTP/Elixir), rust
├── desktop/           compositor, shell (Qt/QML), widgets, themes
├── infrastructure/    networking, storage, virtualization
├── tools/             outillage interne
└── tests/             tests automatisés et scénarios de panne
```

## Démarrage (Phase 0)

Prérequis : macOS arm64, `brew install qemu xorriso`.

```sh
# Voie automatisée (recommandée) — installation sans écran, provisioning et
# snapshot « clean-baseline » en une commande :
infrastructure/virtualization/qemu/mirai-vm.sh autoinstall
```

Voie manuelle pas à pas :

```sh
# 1. Provisionner l'environnement VM (télécharge FreeBSD 15.1 aarch64, vérifie les sommes)
infrastructure/virtualization/qemu/mirai-vm.sh fetch

# 2. Créer le disque (ZFS conseillé à l'installation) et le firmware UEFI
infrastructure/virtualization/qemu/mirai-vm.sh create

# 3. Démarrer l'installateur ; accès console via VNC : vnc://localhost:5900
infrastructure/virtualization/qemu/mirai-vm.sh install

# 4. Après installation : appliquer le socle de développement (utilisateur admin, SSH, toolchains)
#    (à exécuter DANS la VM, en root)
sh ./infrastructure/virtualization/provision/phase0-provision.sh

# 5. Snapshot de référence « propre »
infrastructure/virtualization/qemu/mirai-vm.sh snapshot clean-baseline
```

Démarrer la VM installée : `infrastructure/virtualization/qemu/mirai-vm.sh run`
(console VNC `vnc://localhost:5900`, SSH `ssh -p 2222 mirai@localhost`).

## Développer sur MIRAI OS (sans console)

Tant que le poste graphique n'existe pas, la VM se pilote depuis l'hôte par SSH via la
passerelle `mirai-dev.sh` :

```sh
dev=infrastructure/virtualization/qemu/mirai-dev.sh
"$dev" status          # noyau, environnement de boot, espace, dépôt
"$dev" push            # synchronise ce dépôt vers /home/mirai/mirai (« faraday »)
"$dev" run 'uname -i'  # exécute une commande dans la VM (« delamain »)
"$dev" shell           # shell distant
"$dev" kernel          # compile le noyau MIRAI dans la VM
"$dev" kernel-debug    # compile le noyau MIRAI_DEBUG pour une session de diagnostic
"$dev" diag            # collecte un instantané de diagnostic noyau
"$dev" measure         # relève les mesures noyau reproductibles (« avant/après »)
"$dev" session-measure # relève les mesures de la session graphique
"$dev" gui             # démarre la session Wayland et ouvre la session VNC
```

Le compte `mirai` dispose de `sudo` sans mot de passe pour automatiser cette voie.

## Session graphique (Wayland)

La VM n'expose **ni KMS/DRM** (`/dev/dri`) **ni framebuffer** (`/dev/fb0`) : le noyau ne
fournit que `vt(4)` adossé à `virtio_gpu`, sans mode-setting. Un compositor Wayland à
backend DRM est donc impossible sur ce banc. La session est lancée en backend *headless*
(rendu logiciel **pixman**) et exposée par **wayvnc** :

```sh
infrastructure/virtualization/qemu/mirai-dev.sh gui   # -> vnc://localhost:5902
```

Le mot de passe de connexion est consigné dans `vnc-password.txt`, **à la racine du
dépôt**. La commande `gui` le pousse dans la VM et `session-headless.sh` en dérive la
configuration d'authentification de wayvnc (auth activée, clients VNC hérités type
Partage d'écran macOS tolérés). Le fichier n'est **pas** versionné (voir `.gitignore`) ;
s'il est absent, la session est exposée sans mot de passe.

`mirai-vm.sh` redirige le port de l'hôte `MIRAI_WAYVNC_PORT` (défaut 5902) vers le port
5900 de la VM ; un tunnel SSH est établi automatiquement en secours. Le lanceur de session
côté VM est [session-headless.sh](desktop/compositor/session-headless.sh).

Détails : [mirai-vm.sh](infrastructure/virtualization/qemu/mirai-vm.sh),
[phase0-provision.sh](infrastructure/virtualization/provision/phase0-provision.sh) et
[diagnostics kernel](documentation/kernel/diagnostics.md).
Procédure pas à pas complète : [phase0-install.md](documentation/phase0-install.md).

### Mesures de la session

L'empreinte mémoire et le coût CPU du bureau se suivent avec `mirai-dev.sh session-measure`
([`tools/session-measure.sh`](tools/session-measure.sh), relevé dans la VM), dans le même esprit
que le [`kernel-measure.sh`](tools/kernel-measure.sh) du noyau : un relevé reproductible, à
comparer d'une itération à l'autre. Relevé de référence — VM aarch64 (6 vCPU, 8 Gio), session
complète au repos (rendu logiciel pixman) :

| Processus | RSS | VSZ | %CPU |
| --- | --- | --- | --- |
| `sway` (compositor) | 39,2 Mio | 64,2 Mio | 4,5 |
| `waybar` (barre d'état) | 40,5 Mio | 158,8 Mio | 2,0 |
| `mirai-wallpaper` (fond animé) | 52,8 Mio | 110,4 Mio | 17,4 |
| `wayvnc` (exposition VNC) | 34,8 Mio | 138,8 Mio | 0,0 |
| `fcitx5` (méthode de saisie) | 64,7 Mio | 145,9 Mio | 0,0 |
| `mako` (notifications) | 10,1 Mio | 29,1 Mio | 0,0 |
| `mirai-dash` (console Qt/QML) | 201,5 Mio | 489,6 Mio | 1,1 |
| **Total session** | **443,7 Mio** | | |

Soit ≈ **5,4 %** de la mémoire physique. Deux postes dominent : `mirai-dash` en mémoire (pile
Qt6 + interpréteur QML) et `mirai-wallpaper` en CPU (animation GIF en rendu **logiciel**). Le
`%CPU` est un instantané (moyenne lissée lue dans `ps`), à comparer entre relevés, pas une
mesure de charge absolue.

## Shell graphique et identité visuelle

Direction artistique : *Serial Experiments Lain* (le Wired) × *Evangelion / NERV* —
instrumentation dense mais lisible, alertes explicites. Le thème est centralisé sous
[`desktop/themes/mirai/`](desktop/themes/mirai/) et référencé par `sway.conf` : barre
`waybar`, terminal `foot`, lanceur `fuzzel`, notifications `mako`, écran de verrouillage
`swaylock`, fond animé.

Palette : `void #06070A`, orange **NERV** `#FF6A00`, ambre `#FF9E00`, cyan **Wired**
`#22D3EE`, alerte `#E2231A`.

Animations et GIFs, **jamais placés dans une zone de lecture ni de saisie** :

- **Fond animé** — `mirai-wallpaper`, un client Wayland natif (GTK3 + gtk-layer-shell, voir
  [desktop/shell](desktop/shell/)) qui affiche `wallpaper.png` en couche de fond et y anime
  `wallpaper.gif` ; repli automatique sur `swaybg` s'il n'est pas compilé.
- **Widgets de barre animés** — `custom/wired`, `custom/eq`, `custom/scan`, `brandpulse`,
  alimentés par `status.sh anim …`.
- **Console d'ambiance MAGI** — `magi.sh` (fenêtre `foot`), télémétrie NERV/MAGI animée ;
  ouvrir avec `Mod4+Maj+m`.
- **Verrouillage** — `Mod4+Échap` (`swaylock` : anneau NERV visible au repos, cyan en
  vérification, rouge en échec).
- **Notifications** — `mako` (bord orange, fond noir translucide), rendues possibles par le
  bus de session D-Bus créé dans `session-headless.sh` (`dbus-run-session`).
- **Console de télémétrie** — `mirai-dash`, première application **Qt6 / Qt Quick** : une fenêtre
  native qui reprend les relevés de la barre (noyau, environnement de démarrage, ZFS, modules,
  réseau, saisie) et permet de changer de méthode de saisie. Ouvrir avec `Mod4+Maj+d`
  (voir [desktop/widgets/mirai-dash](desktop/widgets/mirai-dash/)).

Décisions associées : [ADR-0009](documentation/decisions/DECISIONS.md) (compositor),
ADR-0011 (fond animé par client natif), ADR-0012 (identité visuelle et animations),
ADR-0014 (première application Qt/QML).

## Support multilingue (latin, cyrillique, japonais, chinois)

MIRAI **affiche et saisit** les textes en latin, cyrillique, japonais et chinois. Le support est
centralisé sous [`desktop/i18n/`](desktop/i18n/) et appliqué par
[`setup-i18n.sh`](desktop/i18n/setup-i18n.sh) (idempotent, en root dans la VM — directement ou via
`mirai-dev.sh i18n`, qui est aussi appelé par `mirai-dev.sh gui`).

- **Polices** — Noto : `noto-basic` (latin + cyrillique), `noto-jp` / `noto-sc` / `noto-tc` / `noto-kr`
  (CJK). Elles sont assemblées en une pile unique par le *drop-in* fontconfig
  [`fontconfig-mirai.conf`](desktop/i18n/fontconfig-mirai.conf), installé en
  `/usr/local/etc/fonts/conf.d/99-mirai.conf`.
- **Locales** — les locales UTF-8 (`en_US`, `ja_JP`, `zh_CN`, `ru_RU`) **sont déjà fournies par la
  base FreeBSD** ; la session en sélectionne une via `MIRAI_LANG` (défaut `en_US.UTF-8`) dans
  [`session-headless.sh`](desktop/compositor/session-headless.sh).
- **Saisie (IME)** — `fcitx5` avec les moteurs `anthy` (japonais) et `pinyin` (chinois), plus les
  claviers US (latin) et RU (cyrillique). Le profil [`fcitx5/profile`](desktop/i18n/fcitx5/profile)
  est installé dans `~/.config/fcitx5/`. `sway.conf` lance `fcitx5 -d` pour qu'il partage le bus de
  session D-Bus ; les clients GTK/Qt/X s'y connectent via `GTK_IM_MODULE` / `QT_IM_MODULE` /
  `XMODIFIERS`.
- **Rendu** — les polices de repli sont câblées explicitement dans le terminal
  ([`foot.ini`](desktop/themes/mirai/foot.ini)) et la barre
  ([`waybar/style.css`](desktop/themes/mirai/waybar/style.css)).

Bascule de moteur : `Ctrl+Espace` active/désactive l'IME ; le moteur actif se choisit dans le menu
fcitx5 (`Ctrl+Shift` passe au suivant). La barre d'état expose aussi un **indicateur IME**
(`custom/ime`) : `A` en veille (saisie latin directe), ou le glyphe du moteur actif (`あ` japonais,
`中` chinois, `RU` cyrillique) en Wired cyan. **Clic gauche** bascule l'IME, **clic droit** passe au
moteur suivant (`status.sh ime` / `ime-next`). Décision associée :
[ADR-0013](documentation/decisions/DECISIONS.md).

## Gestionnaire de paquets (pacman)

MIRAI embarque **pacman** (port `sysutils/pacman`, libalpm) comme gestionnaire
de paquets natif. Le parc de binaires reste celui de FreeBSD : `tools/pacman/`
fait le pont entre le format `.pkg` de `pkg(8)` (manifeste `+MANIFEST`) et le
format ALPM de pacman (`.pkg.tar.zst` + `.PKGINFO`).

```
tools/pacman/
├── pkg2alpm.py      convertit un .pkg FreeBSD en .pkg.tar.zst (avec .PKGINFO)
├── mirai-repo.sh    télécharge, convertit et publie le dépôt ALPM « mirai »
├── pacman.conf      configuration de pacman (préfixe /usr/local/pacman)
└── mirai-pacman.sh  point d'entrée : dépôt à jour, config, puis pacman
```

`mirai-repo.sh` résout la **clôture de dépendances** (`pkg rquery`) et ne publie
que les paquets réellement demandés et leurs dépendances : le dépôt est
reconstruit à neuf à chaque exécution (idempotent). Le dépôt est **local**
(`file:///usr/local/var/cache/mirai/repo`) et non signé (`SigLevel = Never`).

```sh
# À exécuter dans la VM, en root.
tools/pacman/mirai-pacman.sh -Ss <motif>      # recherche
MIRAI_REPO_PKGS="editors/nano" \
  tools/pacman/mirai-pacman.sh -S nano        # installation (+ dépendances)
tools/pacman/mirai-pacman.sh -Q               # paquets suivis par pacman
tools/pacman/mirai-pacman.sh -R <paquet>      # suppression
```

pacman installe sous le préfixe `/usr/local/pacman` : il n'empiète donc pas sur
la base de `pkg(8)`. **Limites** : les paquets restent des binaires FreeBSD
(seule l'enveloppe est traduite) ; le dépôt n'est pas un miroir complet du
dépôt FreeBSD (seuls les paquets demandés sont publiés) ; les scripts
d'installation `pkg` (`+INSTALL`, `+POST_INSTALL`) ne sont pas traduits.

## Orchestrateur BEAM (Phase 2)

L'orchestration OTP vit dans [`runtime/beam/`](runtime/beam/). Elle démarre un unique
`system_supervisor` — groupes `security`, `network`, `storage`,
`system_supervisor_local` — à intensité de redémarrage bornée, et parle aux services
natifs via un contrat binaire versionné (`Mirai.Protocol`, cf. ADR-0007). Le
gestionnaire de connexion `Mirai.Native.Connection` détecte les défaillances et reprend
avec un backoff borné.

La BEAM ne tourne jamais en root (`Mirai.Runtime`) et ne se connecte qu'à une socket
conforme à l'identité déclarée du service (`Mirai.Native.Service`) : présente, de type
socket, sans aucun droit pour le monde (ADR-0008). Côté système, le groupe partagé et le
répertoire des sockets sont posés par `system/services/identity-provision.sh`.

```sh
cd runtime/beam
mix test        # compilation (zéro avertissement) + tests
```

## État

Phase 0 close — socle de développement opérationnel (VM FreeBSD 15.1 aarch64,
toolchains, `clean-baseline`). Phase 1 en cours — kernel `MIRAI` (socle de diagnostic et
de mesure validé en boot réel : `DDB`, `DTrace`, `vmstat` ; cinquante-six passes
soustractives
menées, boots propres : instrumentation (`USB_DEBUG`, `HID_DEBUG`), pilotes isolés
(`em`, `axa`), 19 pilotes réseau filaire non-virtio, le support des plateformes SoC
(97 pilotes + 19 `options SOC_*`), les contrôleurs de bus absents, les hyperviseurs
non-QEMU et le stockage NVMe, les systèmes de fichiers optique et réseau non montés, les
frameworks de bus de plateforme FDT/SoC, le stockage amovible absent, les interfaces
réseau logicielles de tunnel, la pile SCSI/CAM inutilisée, les options de pile réseau sans
usage, les transports virtio non utilisés, la compatibilité binaire héritée, la
virtualisation de la pile réseau (VIMAGE), l'IPC System V, les grappes RAID logicielles
(GEOM_RAID), le vidage mémoire réseau, les extensions PCI avancées, le délestage TLS
noyau, la comptabilité de ressources des prisons, l'audit de sécurité, le cadre MAC,
`procfs`, les fonctions UFS optionnelles, les framebuffers non utilisés, le framework
`iflib` orphelin, le bus I2C embarqué, les modes d'amorçage alternatifs, le framework
d'extensibilité TCP `TCP_HHOOK`, le support NUMA inerte, le vidage mémoire chiffré `EKCD`, la discipline PPS `PPS_SYNC`, les chaînes de messages d'erreur étendus, le cadre `stack(9)`, la limitation de débit TX TCP `RATELIMIT`, le contournement d'errata CPU Cavium ThunderX `THUNDERX_PASS_1_1_ERRATA`, la couche de compatibilité Linux orpheline `COMPAT_LINUXKPI`, le routage avancé inutilisé `ROUTE_MPATH`/`FIB_ALGO`, la décompression XZ orpheline `device xz`, l'extension temps-réel POSIX P1003.1B orpheline `_KPOSIX_PRIORITY_SCHEDULING`, la pseudo-interface réseau 802.1Q `device vlan`, le générateur aléatoire matériel Armv8.5 RNDR non exposé par la cible `device armv8_rng`, le schéma de partitionnement hérité disklabel BSD `GEOM_PART_BSD`, le chargeur de firmware noyau `firmware(9)` orphelin `device firmware` puis le schéma de partitionnement MBR (DOS) orphelin `GEOM_PART_MBR` puis le cadre de pseudo-systèmes de fichiers orphelin depuis le retrait de `PROCFS` `PSEUDOFS` puis la pile IPv6 retirée au profit d'une cible IPv4 seule `INET6` puis le système de fichiers en mémoire non monté `TMPFS` puis la famille UFS/FFS non montée `FFS`/`SOFTUPDATES` puis le framework Flattened Device Tree inutilisé, la cible démarrant en ACPI `FDT` puis les frameworks de plateforme embarquée devenus orphelins après ce retrait `clk`/`phy`/`regulator` puis les périphériques de plateforme virt déclarés mais non exercés `acpi_ged`/`armv8crypto` puis le pilote SMBIOS non consommé `smbios`,
noyau
ramené de 18 590 360 à 7 815 232 o, soit −10 775 128 o / −57,9 %). Phase 2 avancée — orchestration
BEAM dans
`runtime/beam/`, identités et permissions par service figées (ADR-0008). Voir
[ARCHITECTURE.md](documentation/architecture/ARCHITECTURE.md) et
[ROADMAP.md](documentation/roadmap/ROADMAP.md).
