# Configuration du kernel — principes et procédure

## Fichiers

| Fichier | Rôle |
| --- | --- |
| `MIRAI` | Configuration `KERNCONF` principale, dérivée de `GENERIC` |
| `MIRAI_DEBUG` | Configuration de debug, dérivée de `MIRAI` avec instrumentation noyau |

## Règles

1. **Soustractif avant additif.** On retire d'abord ce qui est inutile à la cible, on
   mesure, puis on ajoute. Un ajout sans mesure préalable n'est pas justifié.
2. **Proximité avec l'amont.** La configuration reste lisible comme une dérive de
   `GENERIC`. Un relecteur FreeBSD doit pouvoir comprendre chaque écart en quelques
   secondes.
3. **Un écart = une ligne documentée.** Chaque `nodevice` / `nooptions` / `options`
   est justifié dans `MIRAI` avec l'impact observé.
4. **Séparer debug et production.** L'instrumentation lourde (DDB interactif, KDB,
   hooks DTrace) vit dans `MIRAI_DEBUG`, jamais dans la configuration de production.
5. **Ne jamais casser le boot.** ZFS, réseau, mécanisme de récupération et scheduler
   sont intouchables sans validation par un boot réel en VM.

## Procédure de modification

Prérequis : `/usr/src` sur `releng/15.1` (voir `phase0-provision.sh`,
variable `MIRAI_FETCH_SRC=1`).

```sh
cd /usr/src
# 1. Compiler
make -j"$(sysctl -n hw.ncpu)" buildkernel TARGET=arm64 TARGET_ARCH=aarch64 KERNCONF=MIRAI

# 2. Mesurer (taille, temps de boot, empreinte)
ls -lh /usr/obj/usr/src/arm64.aarch64/sys/MIRAI/kernel

# 3. Booter sur le nouveau kernel puis vérifier
uname -i                      # doit afficher MIRAI
dmesg | head -20

# 4. Installer seulement si le boot est propre et réversible
```

### Installation sur un système `pkgbase` (FreeBSD 15.x)

La base est installée par paquets (`FreeBSD-kernel-generic`) : `make installkernel`
refuse d'écraser `/boot/kernel` (il protège la cohérence de la base de paquets). On
installe donc le kernel `MIRAI` **à côté**, dans `/boot/kernel.MIRAI`, ce qui laisse le
`GENERIC` packagé intact comme repli :

```sh
cd /usr/src
make installkernel KERNCONF=MIRAI INSTKERNNAME=kernel.MIRAI

# Le chargeur démarre alors MIRAI par défaut (repli manuel : kernel="kernel")
echo 'kernel="kernel.MIRAI"' >> /boot/loader.conf
```

Au démarrage, `kern.bootfile` doit valoir `/boot/kernel.MIRAI/kernel`. Le menu du
chargeur détecte automatiquement les deux noyaux (`kernels_autodetect`), ce qui rend le
repli immédiat sans outil supplémentaire.

### Ensemble de modules livré (`MODULES_OVERRIDE`)

Par défaut, `buildkernel`/`installkernel` construisent et installent **tous** les modules
de `sys/modules` (663 `.ko`, ≈ 39 Mo), alors que la cible n'en charge que quelques-uns.
Pour ne livrer que le jeu nécessaire, on restreint le build par `MODULES_OVERRIDE` (variable
lue par `sys/modules/Makefile` : `SUBDIR=${MODULES_OVERRIDE}`, sélection **récursive** des
sous-arbres) :

```sh
MODULES_OVERRIDE="zfs acl_nfs4 xdr hid virtio"
sudo env MODULES_OVERRIDE="$MODULES_OVERRIDE" \
  make -C /usr/src -j"$(sysctl -n hw.ncpu)" buildkernel \
       TARGET=arm64 TARGET_ARCH=aarch64 KERNCONF=MIRAI
sudo env MODULES_OVERRIDE="$MODULES_OVERRIDE" \
  make -C /usr/src -j"$(sysctl -n hw.ncpu)" installkernel \
       TARGET=arm64 TARGET_ARCH=aarch64 KERNCONF=MIRAI INSTKERNNAME=kernel.MIRAI
```

Résultat mesuré : `/boot/kernel.MIRAI/` passe de 663 `.ko` (42 Mo) à 30 `.ko` (7,1 Mo),
soit **≈ −35 Mo** d'empreinte livrée, boot inchangé (mêmes 7 modules chargés). La liste est
celle de la cible QEMU actuelle : tout ajout matériel impose de l'enrichir, ou de revenir à
l'ensemble complet (`ALL_MODULES`). Détails et relevés : `documentation/kernel/modules.md` §8.

### Compilation depuis l'hôte, sans console

La passerelle de développement `mirai-dev.sh` (routine « delamain ») pilote la VM à
distance :

```sh
infrastructure/virtualization/qemu/mirai-dev.sh kernel      # buildkernel dans la VM
infrastructure/virtualization/qemu/mirai-dev.sh measure     # relevé de mesures reproductible
infrastructure/virtualization/qemu/mirai-dev.sh run 'uname -i'
```

### Mesure reproductible (« mesurer avant de retirer »)

Aucun retrait n'est justifié sans mesure avant/après. Le harnais
`tools/kernel-measure.sh` produit un relevé comparable (identité, `bootfile`, taille du
noyau, révision des sources, CPU/mémoire, nombre de modules) :

```sh
infrastructure/virtualization/qemu/mirai-dev.sh measure reference        # état courant
# ... appliquer une modification dans kernel/config/MIRAI ...
infrastructure/virtualization/qemu/mirai-dev.sh measure sans-serie-usb   # état après
```

Le label sert de repère entre deux relevés. Pour archiver une série dans la VM :

```sh
MIRAI_MEASURE_LOG=/home/mirai/mirai-mesures.md \
  sh tools/kernel-measure.sh reference
```

Le temps de compilation n'est pas capturé par le harnais : le relever au moment du build
(`time make -j"$(sysctl -n hw.ncpu)" buildkernel KERNCONF=MIRAI`).

### Procédure de passe soustractive

Une passe = **un retrait documenté, mesuré, réversible** :

1. Créer un environnement de boot de repli (`bectl create avant-soustraction-<sujet>`).
2. Mesurer l'état courant (`mirai-dev.sh measure avant-<sujet>`).
3. Retirer **un seul sujet** : soit un élément isolé (`nodevice` / `nooptions`), soit un
   ensemble cohérent d'un même sujet (p. ex. tous les pilotes réseau filaire non-virtio),
   chaque ligne portant un commentaire en regard.
4. Recompiler, installer sous `/boot/kernel.MIRAI`, rebooter.
5. Vérifier que le boot est propre (`uname -i`, `dmesg`, services critiques).
6. Mesurer à nouveau (`mirai-dev.sh measure apres-<sujet>`) et consigner l'écart
   (taille, boot, mémoire) dans les « Mesures de référence » ci-dessous.
7. Si le boot régresse : restaurer l'entrée de boot précédente et annuler le retrait.
8. Commit séparé portant le sujet de la passe, mesure à l'appui.

### Configuration de debug dédiée

Le noyau de production reste `MIRAI`. Pour le diagnostic, utiliser `MIRAI_DEBUG`
(`kernel/config/MIRAI_DEBUG`). `MIRAI` hérite de `GENERIC`, qui fournit déjà `KDB`,
`KDB_TRACE`, `KDTRACE_HOOKS`, `KDTRACE_FRAME`, `DDB_CTF` et `INCLUDE_CONFIG_FILE`
(via `std.arm64`) — inutile de les redéclarer. Le seul ajout propre à `MIRAI_DEBUG` est :

- `DDB` — le débogueur interactif, absent de `GENERIC`. Sans lui, KDB n'a aucun
  backend et `debug.kdb.available` reste vide.

Compilation et installation dans la VM :

```sh
cd /usr/src
make -j"$(sysctl -n hw.ncpu)" buildkernel TARGET=arm64 TARGET_ARCH=aarch64 KERNCONF=MIRAI_DEBUG
make installkernel TARGET=arm64 TARGET_ARCH=aarch64 KERNCONF=MIRAI_DEBUG INSTKERNNAME=kernel.MIRAI_DEBUG
sysrc -f /boot/loader.conf kernel=kernel.MIRAI_DEBUG   # non destructif : remplace l'entrée
reboot
```

Retour au noyau stable : `sysrc -f /boot/loader.conf kernel=kernel.MIRAI`, puis `reboot`.

Depuis l'hôte :

```sh
infrastructure/virtualization/qemu/mirai-dev.sh kernel-debug
infrastructure/virtualization/qemu/mirai-dev.sh diag
```

Le script `diag` capture un instantané minimal : identité du noyau, `kern.bootfile`,
environnements de boot, modules chargés, aperçu `dtrace`, état mémoire (`vmstat`) et
fin de `dmesg`.

### Crash dumps

Le provisioning active par défaut :

```sh
dumpdev="AUTO"
savecore_enable="YES"
```

Les dumps sont sauvegardés dans `/var/crash`. Avant une modification de noyau, vérifier
que cet espace existe et qu'un environnement de boot de repli est présent.


## Retour arrière

Avant toute installation de kernel, vérifier qu'un environnement de boot de retour est
disponible :

```sh
bectl list                    # doit contenir clean-baseline
bectl create avant-kernel-$(date +%Y%m%d)
```

En cas de boot cassé : depuis le menu de boot FreeBSD, sélectionner l'environnement de
boot précédent, ou charger le `GENERIC` packagé encore présent dans `/boot/kernel`
(entrée détectée automatiquement par le chargeur).

## Jalons de la Phase 1

- [x] Sources `releng/15.1` présentes dans `/usr/src`
- [x] `KERNCONF MIRAI` compile sans avertissement
- [x] Boot reproductible en VM sur le kernel `MIRAI`
- [x] Mesures de référence enregistrées (taille, boot, mémoire)
- [x] Première passe soustractive documentée avec impact mesuré
- [x] Outils de diagnostic préparés dans le dépôt (`MIRAI_DEBUG`, `diag`, crash dumps)
- [x] Validation en VM de `ddb`, `dtrace`, `vmstat` (boot réel de `MIRAI_DEBUG` ;
  `systat` vérifié présent, non exercé car interactif)

## Mesures de référence

Enregistrées le 11 décembre 2026, VM aarch64 (6 vCPU, 8 Gio, HVF).

| Mesure | Valeur |
| --- | --- |
| Révision des sources | `releng/15.1-n283562-96841ea08dcf` |
| `uname -i` | `MIRAI` |
| Noyau compilé | 18 Mio (`/usr/obj/usr/src/arm64.aarch64/sys/MIRAI/kernel`) |
| Durée `buildkernel` | 458 s (`make -j6`, cache ccache froid) |
| `bootfile` au boot | `/boot/kernel.MIRAI/kernel` |

Ces valeurs servent de point zéro : toute passe soustractive doit être comparée à cette
référence. Le relevé est reproduit par `mirai-dev.sh measure reference` ; chaque passe
soustractive ajoute une ligne « avant/après » avec l'écart mesuré.

### Passes soustractives

Chaque ligne correspond à **un** retrait documenté dans `kernel/config/MIRAI`, mesuré
par un boot réel (`mirai-dev.sh measure avant-… / apres-…`).

| # | Date | Élément retiré | Taille avant | Taille après | Écart | Boot |
| --- | --- | --- | --- | --- | --- | --- |
| 1 | 2026-12-11 | `nooptions USB_DEBUG` | 18 590 360 o | 18 541 880 o | −48 480 o (−0,26 %) | propre, USB fonctionnel |
| 2 | 2026-12-11 | `nooptions HID_DEBUG` | 18 541 880 o | 18 541 672 o | −208 o (−0,001 %) | propre, HID fonctionnel |
| 3 | 2026-12-11 | `nodevice em` | 18 541 672 o | 18 190 280 o | −351 392 o (−1,90 %) | propre, réseau fonctionnel |
| 4 | 2026-12-11 | `nodevice axa` | 18 190 280 o | 18 093 256 o | −97 024 o (−0,53 %) | propre, réseau fonctionnel |
| 5 | 2026-12-11 | NIC filaire non-virtio (19 pilotes : `ix`, `re`, `msk`, `bge`, `vnic`, `al_eth`, `muge`, `ure`, `mlx5`/`mlx5en`/`mlxfw`, `cgem`, `genet`, `neta`, `dpaa2`, `enetc`, `eqos`, `ffec`, `awg`) | 18 093 256 o | 16 360 016 o | −1 733 240 o (−9,58 %) | propre, réseau fonctionnel |
| 6 | 2026-12-11 | Pilotes de périphériques intégrés SoC (97 `nodevice`) + 19 `options SOC_*` | 16 360 016 o | 14 445 824 o | −1 914 192 o (−11,70 %) | propre, réseau/virtio fonctionnels |
| 7 | 2026-12-11 | Contrôleurs de bus absents (`ahci`, `mmc`/`mmcsd`, `mii`/`miibus`/`mdio`, `uhci`/`ohci`/`ehci`, `netmap`, `sound`, `pci_n1sdp`/`arm_doorbell`/`scmi`) | 14 445 824 o | 13 430 376 o | −1 015 448 o (−7,03 %) | propre, réseau/USB/virtio fonctionnels |
| 8 | 2026-12-11 | Hyperviseurs non-QEMU et stockage NVMe (`pvscsi`, `vmx`, `hyperv`, `nvme`, `nvd`) | 13 430 376 o | 13 075 200 o | −355 176 o (−2,64 %) | propre, virtio/blocs fonctionnels |
| 9 | 2026-12-11 | Systèmes de fichiers optique et réseau (`CD9660`, `NFSCL`, `NFSD`, `NFSLOCKD`, `NFS_ROOT`) | 13 075 200 o | 11 960 560 o | −1 114 640 o (−8,52 %) | propre, ZFS/msdosfs/tmpfs montés, réseau intact |
| 10 | 2026-12-11 | Frameworks de bus de plateforme FDT/SoC (`syscon`, `nvmem`, `hwreset`, `icee`, `iicmux`, `spibus`, `mmio_sram`, `gpioled`, `gpioregulator`, `pwm`, `fdt_pinctrl`, `pl061`, `pl031`) | 11 960 560 o | 11 914 680 o | −45 880 o (−0,38 %) | propre, ACPI/PCI + virtio, ZFS/msdosfs/ réseau intacts |
| 11 | 2026-12-11 | Stockage amovible absent du matériel (`cd` optique, `umass` USB) | 11 914 680 o | 11 835 856 o | −78 824 o (−0,66 %) | propre, virtio-blk, ZFS monté |
| 12 | 2026-12-11 | Interfaces réseau logicielles de tunnel (`gif`, `tuntap`) | 11 835 856 o | 11 752 056 o | −83 800 o (−0,71 %) | propre, `vtnet0`/`lo0` intact |
| 13 | 2026-12-11 | Pile SCSI/CAM non utilisée (`virtio_scsi`, `scbus`, `da`, `pass`) | 11 752 056 o | 11 258 720 o | −493 336 o (−4,20 %) | propre, racine ZFS sur `vtbd0p3` intacte |
| 14 | 2026-12-11 | Options de pile réseau sans usage (`SCTP_SUPPORT`, `TCP_OFFLOAD`, `TCP_RFC7413`, `TCP_BLACKBOX`, `IPSEC_SUPPORT`, `IPSEC_OFFLOAD`, `IEEE80211_DEBUG`, `IEEE80211_SUPPORT_MESH`) | 11 258 720 o | 11 040 424 o | −218 296 o (−1,94 %) | propre, TCP/UDP de base + `vtnet0` intacts |
| 15 | 2026-12-11 | Transports/protocoles virtio non utilisés (`virtio_mmio`, `virtio_scmi`) | 11 040 424 o | 11 028 880 o | −11 544 o (−0,10 %) | propre, virtio-pci (`vtnet0`/`vtblk0`/`vtgpu0`) intact |
| 16 | 2026-12-11 | Compatibilité binaire héritée (`COMPAT_FREEBSD32`, `COMPAT_FREEBSD11` à `COMPAT_FREEBSD14`) | 11 028 880 o | 10 878 600 o | −150 280 o (−1,36 %) | propre, binaires natifs FreeBSD 15 intacts |
| 17 | 2026-12-11 | Virtualisation de la pile réseau (`VIMAGE`, socle réseau des prisons) | 10 878 600 o | 10 671 192 o | −207 408 o (−1,91 %) | propre, `vtnet0`/`lo0`, pile TCP/IP native intacte |
| 18 | 2026-12-11 | IPC System V (`SYSVSHM`, `SYSVSEM`, `SYSVMSG`) | 10 671 192 o | 10 587 312 o | −83 880 o (−0,79 %) | propre, IPC POSIX intact, boot et réseau OK |
| 19 | 2026-12-11 | Grappes RAID logicielles (`GEOM_RAID`) | 10 587 312 o | 10 384 136 o | −203 176 o (−1,92 %) | propre, disque unique + pool ZFS intacts |
| 20 | 2026-12-11 | Vidage mémoire réseau (`DEBUGNET`, `NETDUMP`) | 10 384 136 o | 10 303 632 o | −80 504 o (−0,78 %) | propre, DDB/KDB et vidage local (`dumpdev`) intacts |
| 21 | 2026-12-11 | PCI avancé absent (`PCI_HP`, `PCI_IOV`) | 10 303 632 o | 10 295 616 o | −8 016 o (−0,08 %) | propre, bus PCI et virtio intacts |
| 22 | 2026-12-11 | Délestage TLS du noyau (`KERN_TLS`) | 10 295 616 o | 10 189 880 o | −105 736 o (−1,03 %) | propre, crypto (ZFS) et pile réseau intactes |
| 23 | 2026-12-11 | Comptabilité de ressources des prisons (`RACCT`, `RCTL`, `RACCT_DEFAULT_TO_DISABLED`) | 10 189 880 o | 10 159 872 o | −30 008 o (−0,29 %) | propre, `JAIL` absent (aucune prison), mécanisme de récupération intact |
| 24 | 2026-12-11 | Audit de sécurité (`AUDIT`, cadre BSM/`auditd`) | 10 159 872 o | 9 981 896 o | −177 976 o (−1,75 %) | propre, stubs des appels `audit` en place, noyau/réseau/ZFS intacts |
| 25 | 2026-12-11 | Cadre MAC (`MAC`, sans aucune politique chargée) | 9 981 896 o | 9 616 880 o | −365 016 o (−3,66 %) | propre, stubs des appels `__mac_*`, isolation par `uid`/`gid` intacte |
| 26 | 2026-12-11 | Système de fichiers procfs (`PROCFS`) | 9 616 880 o | 9 614 776 o | −2 104 o (−0,02 %) | propre, `procfs` non monté, `ps`/`top` via `kvm`/`sysctl` intacts |
| 27 | 2026-12-11 | Fonctions UFS optionnelles non utilisées (`QUOTA`, `UFS_GJOURNAL`, `UFS_ACL`, `UFS_DIRHASH`) | 9 614 776 o | 9 535 192 o | −79 584 o (−0,83 %) | propre, ZFS et ses ACL intacts, UFS/FFS de base conservé |
| 28 | 2026-12-11 | Framebuffers non utilisés (`vt_efifb`, `vt_simplefb`) | 9 535 192 o | 9 534 792 o | −400 o (−0,004 %) | propre, console `vt` fournie par `virtio_gpu` intacte |
| 29 | 2026-12-11 | Framework `iflib` orphelin (ses seuls pilotes consommateurs ont été retirés) | 9 534 792 o | 9 507 424 o | −27 368 o (−0,29 %) | propre, virtio-net `vtnet0`/`lo0` et pile réseau intacts |
| 30 | 2026-12-11 | Bus I2C embarqué non exposé par la cible (`iicbus`, `iic`) | 9 507 424 o | 9 434 272 o | −73 152 o (−0,77 %) | propre, ACPI/PCI + virtio intacts, aucun bus I2C sur la cible |
| 31 | 2026-12-11 | Modes d'amorçage alternatifs non utilisés (`MD_ROOT`, `LINUX_BOOT_ABI`) | 9 434 272 o | 9 434 128 o | −144 o (−0,002 %) | propre, racine ZFS/virtio-blk et chargeur intacts |
| 32 | 2026-12-11 | Framework d'extensibilité TCP inutilisé (`TCP_HHOOK`, hhook(9)) | 9 434 128 o | 9 433 968 o | −160 o (−0,002 %) | propre, pile TCP/IP et CUBIC intacts |
| 33 | 2026-12-11 | Support NUMA non utilisé sur la cible mono-domaine (`NUMA`) | 9 433 968 o | 9 433 360 o | −608 o (−0,006 %) | propre, `vm.ndomains=1`, allocation mémoire/UMA/pagination intacts |
| 34 | 2026-12-11 | Vidage mémoire chiffré non utilisé (`EKCD`) | 9 433 360 o | 9 432 832 o | −528 o (−0,006 %) | propre, vidage mémoire/textdump et noyau de secours intacts |
| 35 | 2026-12-11 | Discipline PPS non utilisée (`PPS_SYNC`) | 9 432 832 o | 9 431 696 o | −1 136 o (−0,012 %) | propre, NTP et boucle de temps (`kern_tc.c`) intacts |
| 36 | 2026-12-11 | Chaînes de messages d'erreur étendus non embarquées (`EXTERR_STRINGS`) | 9 431 696 o | 9 427 600 o | −4 096 o (−0,043 %) | propre, cadre `exterr` et gestion d'erreurs intacts (libellés retirés) |
| 37 | 2026-12-11 | Capture de piles noyau `stack(9)` non utilisée en production (`STACK`) | 9 427 600 o | 9 426 272 o | −1 328 o (−0,014 %) | propre, `KDB`, DTrace et crash dump intacts |
| 38 | 2026-12-11 | Limitation de débit TX TCP non utilisée, héritée de la plateforme Azure (`RATELIMIT`) | 9 426 272 o | 9 413 272 o | −13 000 o (−0,138 %) | propre, pile TCP/IP, CUBIC et pacing logiciel intacts |
| 39 | 2026-12-12 | Contournements d'errata du CPU Cavium ThunderX, plateforme absente (`THUNDERX_PASS_1_1_ERRATA`) | 9 413 272 o | 9 413 280 o | +8 o (0,000 %) | propre, impact **taille neutre** (code mort) ; chemin d'interruption GICv3 allégé |
| 40 | 2026-12-12 | Couche de compatibilité Linux (LinuxKPI) orpheline (`COMPAT_LINUXKPI`) | 9 413 280 o | 9 102 288 o | −310 992 o (−3,30 %) | propre, aucun consommateur compilé (`virtio_gpu` natif, ZFS autonome) ; ≈30 objets en moins |
| 41 | 2026-12-12 | Routage avancé inutilisé : multipath + FIB modulaire (`ROUTE_MPATH`, `FIB_ALGO`) | 9 102 288 o | 9 084 488 o | −17 800 o (−0,196 %) | propre, pile de routage de base, `INET`/`INET6` et route par défaut intactes |
| 42 | 2026-12-12 | Décompression XZ intégrée orpheline, héritée de la plateforme Azure (`device xz`) | 9 084 488 o | 9 077 504 o | −6 984 o (−0,077 %) | propre, chargeur (XZ) et OpenZFS (LZ4/ZSTD) intacts |
| 43 | 2026-12-12 | Extension temps-réel POSIX P1003.1B orpheline (`_KPOSIX_PRIORITY_SCHEDULING`) | 9 077 504 o | 9 076 288 o | −1 216 o (−0,013 %) | propre, stubs `ENOSYS` en repli, ABI `sched_*` intacte ; aligné principe 5 |
| 44 | 2026-12-12 | Pseudo-interface réseau 802.1Q absente de la cible (`device vlan`) | 9 076 288 o | 9 008 016 o | −68 272 o (−0,752 %) | propre, événements `vlan_config`/`vlan_unconfig` jamais déclenchés ; `vtnet0` intact |
| 45 | 2026-12-12 | Générateur aléatoire matériel Armv8.5 RNDR non exposé par la cible (`device armv8_rng`) | 9 008 016 o | 9 007 128 o | −888 o (−0,010 %) | propre, pilote absent du lien (`random_armv8_rndr`/`rndr_mod`), aléa intact (`vtrnd0` + `trng_smccc`) |
| 46 | 2026-12-12 | Schéma de partitionnement hérité « disklabel BSD » non utilisé par la cible (`GEOM_PART_BSD`) | 9 007 128 o | 9 004 936 o | −2 192 o (−0,024 %) | propre, schéma GPT intact (`gpart show`), symboles `g_part_bsd` hors du lien |
| 47 | 2026-12-12 | Chargeur de firmware noyau `firmware(9)` orphelin, aucun pilote compilé ne le sollicite (`device firmware`) | 9 004 936 o | 8 998 736 o | −6 200 o (−0,069 %) | propre, symboles `firmware_*` hors du lien, aucun `device` consommateur compilé |
| 48 | 2026-12-12 | Schéma de partitionnement MBR (DOS) orphelin, plus aucun support amovible sur la cible (`GEOM_PART_MBR`) | 8 998 736 o | 8 996 696 o | −2 040 o (−0,023 %) | propre, GPT intact (`gpart show`), symboles `g_part_mbr` hors du lien |
| 49 | 2026-12-12 | Cadre de pseudo-systèmes de fichiers orphelin depuis le retrait de `PROCFS` (`PSEUDOFS`) | 8 996 696 o | 8 988 504 o | −8 192 o (−0,091 %) | propre, `devfs`/ZFS/MSDOSFS intacts, `pseudofsmodule` hors du lien |
| 50 | 2026-12-12 | Pile IPv6 retirée, cible IPv4 seule (`INET6`) | 8 988 504 o | 8 606 976 o | −381 528 o (−4,245 %) | propre, IPv4 `vtnet0` intacte, symboles `ip6_`/`in6_`/`nd6_` hors du lien, plus aucune adresse IPv6 |
| 51 | 2026-12-12 | Système de fichiers en mémoire non monté par la cible (`TMPFS`) | 8 606 976 o | 8 523 872 o | −83 104 o (−0,966 %) | propre, aucun `tmpfs` monté, ZFS/`devfs`/`MSDOSFS` intacts, symboles `tmpfs` hors du lien |
| 52 | 2026-12-12 | Système de fichiers UFS/FFS non monté par la cible (`FFS`, `SOFTUPDATES`) | 8 523 872 o | 8 151 936 o | −371 936 o (−4,363 %) | propre, ZFS `ONLINE`, `/boot/efi` monté, symboles `ffs_`/`ufs_` résiduels limités à `GEOM_LABEL` (23), 52 → 50 `options` |
| 53 | 2026-12-12 | Framework Flattened Device Tree inutilisé, cible amorcée en ACPI (`FDT`) | 8 151 936 o | 7 916 392 o | −235 544 o (−2,889 %) | propre, précédent amont `LINT-ACPI`, `acpi0`/GICv3/PL011/PCI + virtio intacts, symboles `fdt`/`ofw` 592 → 56, `FDT` hors de la config effective |
| 54 | 2026-12-12 | Frameworks de plateforme embarquée devenus orphelins après la passe 53 (`clk`, `phy`, `regulator`) | 7 916 392 o | 7 824 696 o | −91 696 o (−1,158 %) | propre, débloqué par la passe 53 (plus de consommateur FDT), `gpio` conservé (ACPI), `clk`/`phy`/`regulator` hors de la config effective, 0 symbole résiduel, 37 → 34 `device` |
| 55 | 2026-12-12 | Périphériques de plateforme virt déclarés mais non exercés par la cible (`acpi_ged`, `armv8crypto`) | 7 824 696 o | 7 816 512 o | −8 184 o (−0,105 %) | propre, aucune interruption GED émise (reboot via PSCI), `crypto` conservé (ZFS), 0 symbole résiduel, `armv8_crc32c` provient de `libkern` (indépendant), 34 → 32 `device` |
| 56 | 2026-12-12 | Pilote SMBIOS non consommé par la cible (`smbios`) | 7 816 512 o | 7 815 232 o | −1 280 o (−0,016 %) | propre, seuls appelants (`ipmi_*`, `athk`) absents de `MIRAI`, boot/ZFS/réseau intacts, `efirtc` (source d'heure) conservé, 32 → 31 `device` |

Passe 1 : `USB_DEBUG` n'est qu'une instrumentation du sous-système USB (aucun effet
fonctionnel). Après retrait, l'énumération USB reste nominale (contrôleur `xhci0`,
`usbus0`, clavier et tablette `usbhid` détectés). Le boot environment
`avant-soustraction-usb-debug` permet le retour arrière.

Passe 2 : `HID_DEBUG` commande les macros `DPRINTF`/`DPRINTFN` des pilotes HID
(devenues `do { } while (0)` une fois l'option retirée) : instrumentation seule, aucun
effet fonctionnel. L'amont le retire déjà dans `sys/conf/std.nodebug`. Après retrait,
les périphériques HID restent nominaux (clavier `hkbd0`, tablette `hms0` via `usbhid`)
et `HID_DEBUG` a disparu de `kern.conftxt`. L'écart (208 o) est marginal car seules
quelques chaînes de format sont supprimées. Le boot environment
`avant-soustraction-hid-debug` permet le retour arrière.

Passe 3 : `em` (Intel PRO/1000, e1000/e1000e) est une carte réseau filaire absente de la
cible — la VM QEMU aarch64 « virt » n'expose que virtio-net (`vtnet0`). C'est le premier
retrait d'un **pilote** (et non d'une instrumentation) : il supprime la surface morte
correspondante, à commencer par le plus gros module NIC de la configuration. Après
retrait, le boot reste propre et le réseau est intact (`vtnet0`, `lo0`). Le boot
environment `avant-soustraction-em` permet le retour arrière.

Passe 4 : `axa` (NIC intégrée AMD Opteron A1100) est un autre pilote réseau filaire
absent de la cible virtuelle, retiré après `em`. Même contrôle : boot propre, réseau
intact. Le boot environment `avant-soustraction-axa` permet le retour arrière.

Passe 5 : regroupement d'un **même sujet** — les 19 pilotes de carte réseau filaire de
`GENERIC` qui ne sont pas virtio-net, tous absents du matériel de la cible (le réseau y
est exclusivement `vtnet0`). Retirés en une passe (un seul relevé), ils suppriment une
surface morte importante : −1 733 240 o (−9,58 %). Boot propre, réseau intact
(`vtnet0`, `lo0`). Le boot environment `avant-soustraction-nics` permet le retour
arrière.

Passe 6 : nouveau regroupement d'un **même sujet** — le support des plateformes **SoC**.
`GENERIC` (arm64) inclut un fichier `std.<vendor>` par famille (Allwinner, Annapurna,
Broadcom, Marvell, NXP, Qualcomm, Rockchip, Xilinx…), ce qui compile les pilotes des
contrôleurs *intégrés* (horloges, GPIO/pinmux, I2C/SPI, RTC/watchdog, PMIC/régulateurs,
capteurs, PHY USB, SD/MMC, Ethernet embarqué) **et** active 19 `options SOC_*`. La cible
(VM QEMU aarch64 « virt », ACPI + virtio) n'expose aucun de ces contrôleurs : bus
`acpi`/`pci`, console PL011, stockage virtio-blk/scsi, réseau virtio-net. L'ensemble est
retiré en une passe (97 `nodevice` + 19 `nooptions SOC_*`), sans toucher aux éléments
partagés (`acpi`, `pl011`/`pl061`, `virtio*`/`vtnet`, `uart_ns8250`, `uart`, `pci`, `fdt`,
USB générique `usb`/`xhci`/`ehci`, `bpf`, `firmware`, `hyperv`, `xz`). Effet :
−1 914 192 o (−11,70 %). Boot propre (`uname -i` → `MIRAI`, 0 erreur au `dmesg`, `vtnet0`
et `lo0` présents, ZFS monté). Le boot environment `avant-soustraction-soc` permet le
retour arrière.

> Point d'attention découvert en passe 6 : une partie du code de plateforme SoC n'est pas
> portée par un `device` mais par une `options SOC_*` (p. ex. `tegra_sdhci.c`, déclaré
> `optional fdt soc_nvidia_tegra210`). Retirer le `device` `sdhci` sans retirer
> `SOC_NVIDIA_TEGRA210` casse le lien (`undefined symbol: sdhci_*`). Un retrait de famille
> SoC doit donc couvrir **`device` et `options SOC_*`** ensemble.

Passe 7 : retrait des **contrôleurs de bus et frameworks restants dont le matériel est
absent** de la plateforme virtuelle — stockage SATA (`ahci`) et SD/MMC (`mmc`/`mmcsd`,
sans plus aucun contrôleur hôte depuis la passe 6), couche MII (`mii`/`miibus`/`mdio`,
plus référencée par aucun NIC depuis les passes 5-6 ; `vtnet` utilise `iflib`), USB legacy
(`uhci`/`ohci`/`ehci` : la cible n'expose que XHCI via `qemu-xhci`), `netmap`, `sound`
(aucune carte son) et la plateforme de développement N1 SDP (`pci_n1sdp`, `arm_doorbell`,
`scmi`). Effet : −1 015 448 o (−7,03 %). Boot propre (`uname -i` → `MIRAI`, 0 erreur au
`dmesg`, `vtnet0`/`lo0`, ZFS monté, clavier/tablette USB OK). Le boot environment
`avant-soustraction-controleurs` permet le retour arrière.

Passe 8 : retrait des **hyperviseurs absents de la cible et du stockage NVMe**. La cible
est QEMU/HVF : ni VMware (`pvscsi`, `vmx`) ni Hyper-V (`hyperv`, qui n'est pas le
générateur courant) ne sont présents ; le stockage de la cible est exclusivement
virtio-blk/virtio-scsi (`vtblk0`/`vtscsi0` sur le bus `virtio`), donc `nvme`/`nvd` sont du
code mort. Effet : −355 176 o (−2,64 %). Boot propre (`uname -i` → `MIRAI`, 0 erreur au
`dmesg`, `vtnet0`/`lo0`, ZFS monté). Le boot environment `avant-soustraction-hors-qemu`
permet le retour arrière.

Passe 9 : retrait des **systèmes de fichiers optique et réseau jamais montés par la
cible**. La cible monte exclusivement ZFS (racine et `zroot/*`) et le FAT de la partition
EFI (`/boot/efi`, `msdosfs`). Restaient compilés : `CD9660` (ISO 9660, aucun lecteur
optique) et la suite NFS (`NFSCL` client, `NFSD` serveur, `NFSLOCKD` verrouillage,
`NFS_ROOT` amorçage sans disque). Effet : −1 114 640 o (−8,52 %) — la plus forte baisse
unitaire des passes « logiciels », la pile NFS représentant l'essentiel du volume.
Conservés : ZFS (racine), `MSDOSFS` (partition EFI), `UFS`/`FFS` (repli, images mémoire)
et `TMPFS`. Boot propre (`uname -i` → `MIRAI`, 0 erreur au `dmesg`, `vtnet0`/`lo0`,
racine ZFS et `/boot/efi` en `msdosfs` montés). Le boot environment
`avant-soustraction-fs` permet le retour arrière.

Passe 10 : retrait des **frameworks de bus de plateforme FDT/SoC** devenus vides depuis
la passe 6. La cible s'énumère exclusivement par ACPI/PCI : rien ne s'attache plus aux
bus de plateforme (`simplebus`/FDT). Sont retirés `syscon`, `nvmem`, `hwreset`, `icee`,
`iicmux`, `spibus`, `mmio_sram`, `gpioled`, `gpioregulator`, `pwm`, `fdt_pinctrl` et les
contrôleurs PrimeCell `pl061`/`pl031`. Effet : −45 880 o (−0,38 %) — les pilotes restants
sont de petites unités, la majeure partie du volume FDT/SoC ayant déjà été retirée en
passe 6.

> Point d'attention découvert en passe 10 : ces frameworks génériques sont
> **consommés de façon croisée**. Le premier essai de retrait a cassé le lien
> (`undefined symbol: clk_*`, `regulator_*`, `phy_*`) car `cpufreq_dt.c`/`ofw_cpu.c`
> (via FDT) consomment `clk`/`regulator`, `generic_xhci.c` (XHCI de la cible !) et
> `usb_nop_xceiv.c` consomment `phy`, et `acpi_iicbus.c` consomme `iic`/`iicbus` : ces
> quatre-là sont **retenus**. Un second essai a échoué sur `gpio_pin_*_desc` /
> `gpio_map_gpios_desc` : `regulator_fixed.c` (compilé dès que `device regulator` l'est,
> soit via `cpufreq_dt`/`ofw_cpu`) appelle l'API `gpiobus`, donc `gpio` est **aussi
> retenu** ; seuls ses satellites `gpioregulator`/`gpioled` sont retirés. Leçon :
> vérifier les consommateurs (`grep -rln` du symbole dans `/usr/src/sys`) **avant**
> d'engager une passe sur un framework partagé. Boot propre (`uname -i` → `MIRAI`,
> 0 erreur au `dmesg`, `vtnet0`/`lo0`, racine ZFS et `/boot/efi` en `msdosfs` montés).
> Le boot environment `avant-soustraction-frameworks` permet le retour arrière.

Passe 11 : retrait des **pilotes de stockage amovible** dont le média est absent de la
cible — lecteur optique SCSI/ATAPI (`cd`) et stockage de masse USB (`umass`). Le stockage
de la cible est exclusivement virtio-blk (`vtblk0`) ; l'USB émulé (`qemu-xhci`) ne porte
qu'un clavier et une tablette. Effet : −78 824 o (−0,66 %). Boot propre (`uname -i` →
`MIRAI`, 0 erreur au `dmesg`, `vtnet0`/`lo0`, racine ZFS et `/boot/efi` en `msdosfs`
montés). Le boot environment `avant-soustraction-amovibles` permet le retour arrière.

Passe 12 : retrait des **interfaces réseau logicielles de tunnel** jamais instanciées sur
la cible — tunnels IPv4/IPv6 (`gif`, `gif0`) et interfaces TUN/TAP (`tuntap`). Le réseau
de la cible est `vtnet0` (+ `lo0`), sans tunnel ni interface utilisateur. Effet :
−83 800 o (−0,71 %). Boot propre (`uname -i` → `MIRAI`, 0 erreur au `dmesg`,
`vtnet0`/`lo0`). Le boot environment `avant-soustraction-tunnels` permet le retour
arrière.

Passe 13 : retrait de la **pile SCSI/CAM**, devenue entièrement morte à l'exécution. La
racine de la cible est `virtio-blk` (`vtblk0`/`vtbd0p3`) — un pilote de bloc direct
(bio/GEOM) qui n'emprunte pas CAM ; `virtio-scsi` n'était utilisé que pour booter l'ISO
d'installation (sur le `GENERIC` de l'installeur). Depuis les passes 9 (`cd`) et 11
(`umass`), plus rien ne s'attache à CAM. Sont retirés le transport `virtio_scsi`, le bus
`scbus` (qui entraîne le cœur `cam/cam.c`), le disque `da` et le passthrough `pass`.
C'est la deuxième plus forte baisse depuis le début (−493 336 o, −4,20 %) : le cœur CAM
représente une part notable du noyau. Boot propre (`uname -i` → `MIRAI`, 0 erreur au
`dmesg`, `geom disk list` ne montre que `vtbd0`, pool `zroot` `ONLINE` sur `vtbd0p3`,
`vtnet0`/`lo0`, tous les systèmes de fichiers montés). Le boot environment
`avant-soustraction-scsi` et le `GENERIC` packagé (installeur, CAM inclus) permettent le
retour arrière.

Passe 14 : retrait d'**options de pile réseau** dont la fonctionnalité n'est jamais
sollicitée sur la cible : délestage TCP (`TCP_OFFLOAD`, sans NIC TOE), SCTP
(`SCTP_SUPPORT`), TCP Fast Open (`TCP_RFC7413`), instrumentation de diagnostic TCP
(`TCP_BLACKBOX`) et IPsec (`IPSEC_SUPPORT`/`IPSEC_OFFLOAD`, sans tunnel). Sont jointes
deux options sans-fil inertes faute de pilote radio (`IEEE80211_DEBUG`,
`IEEE80211_SUPPORT_MESH`). Effet : −218 296 o (−1,94 %). Boot propre (`uname -i` →
`MIRAI`, 0 erreur au `dmesg`, `vtnet0`/`lo0` présents, ping local OK, pool `zroot`
`ONLINE`). Le boot environment `avant-soustraction-options-reseau` permet le retour
arrière.

Passe 15 : retrait des **transports/protocoles virtio sans périphérique** sur la cible —
`virtio_mmio` (transport MMIO ; la cible expose ses virtio en PCI, `virtio_pci0..3`) et
`virtio_scmi` (protocole SCMI sur virtio ; la cible s'énumère par ACPI). Effet :
−11 544 o (−0,10 %), gain modeste attendu (ce sont des couches d'attache). Boot propre
(`uname -i` → `MIRAI`, 0 erreur au `dmesg`, `vtgpu0`/`vtnet0`/`vtblk0` toujours détachés
sur `virtio_pci*`, `vtnet0`/`lo0`). Le boot environment
`avant-soustraction-virtio-transports` permet le retour arrière.

Passe 16 : retrait de la **compatibilité binaire héritée** — `COMPAT_FREEBSD32` (exécution
des binaires 32 bits) et les couches d'émulation `COMPAT_FREEBSD11` à `COMPAT_FREEBSD14`.
La cible n'exécute que des binaires **natifs FreeBSD 15 aarch64** (base `pkgbase`
`releng/15.1`, aucun binaire 32 bits, aucun vieux binaire pré-15 lié dynamiquement à une
ancienne ABI). Ces options ne pèsent pas sur le boot mais chargent les tables
d'appel-système (sysent) et les traductions d'ABI historiques. Effet : −150 280 o
(−1,36 %). Boot propre (`uname -i` → `MIRAI`, 0 erreur au `dmesg`, `vtnet0`/`lo0`, racine
ZFS montée). Le boot environment `avant-soustraction-compat` et le `GENERIC` packagé
(compat incluses) permettent le retour arrière si un binaire hérité doit être réintroduit.

Passe 17 : retrait de la **virtualisation de la pile réseau** (`VIMAGE`). Cette option
(présente dans `GENERIC`) rend virtualisables les structures globales du sous-système
réseau (sockets, tables de routage, compteurs, `ifnet`…) : chaque instance (vnet) possède
sa propre copie, ce qui est le socle réseau des **prisons** (`jail`). Or `JAIL` n'est pas
compilé sur la cible (absent de `config -x`) et aucune prison n'est utilisée. Sans
`VIMAGE`, ces objets redeviennent des globaux directs : moins d'indirection, de mémoire
par objet réseau et de code de (dé)allocation par vnet. Effet : −207 408 o (−1,91 %).
Boot propre (`uname -i` → `MIRAI`, 0 erreur au `dmesg`, `vtnet0`/`lo0` présents, pile
TCP/IP native intacte). Le boot environment `avant-soustraction-vimage` et le `GENERIC`
packagé permettent le retour arrière si des prisons/vnet redeviennent nécessaires.

Passe 18 : retrait de l'**IPC System V** — mémoire partagée (`SYSVSHM`), sémaphores
(`SYSVSEM`) et files de messages (`SYSVMSG`), exposés par les appels `shmget`/`semget`/
`msgget`. La cible n'héberge aucun programme lié à l'IPC System V (base `pkgbase`
minimale ; l'IPC moderne passe par POSIX : `shm_open`, `mq_*`, sémaphores POSIX). Sont
joints les crochets MAC correspondants (`mac_sysv_*`), compilés uniquement pour ces objets.
Effet : −83 880 o (−0,79 %). Boot propre (`uname -i` → `MIRAI`, 0 erreur au `dmesg`,
`vtnet0`/`lo0`, IPC POSIX intact). Le boot environment `avant-soustraction-sysv-ipc` et le
`GENERIC` packagé (IPC System V inclus) permettent le retour arrière.

Passe 19 : retrait des **grappes RAID logicielles** (`GEOM_RAID`). Cette option
(`std.arm64`) compile la classe GEOM `geom/raid` — gestionnaires de métadonnées
propriétaires (DDF, Intel, JMicron, NVIDIA, Promise, SiI) et transformations concat/
RAID0/RAID1/RAID1E/RAID5. La cible n'a **qu'un seul disque** (`vtblk0`/`vtbd0`) portant une
partition GPT avec un pool ZFS unique : aucune grappe RAID, donc ces métadonnées et
transformations sont du code mort. Effet : −203 176 o (−1,92 %). Boot propre (`uname -i` →
`MIRAI`, 0 erreur au `dmesg`, `vtnet0`/`lo0`, disque unique et pool `zroot` `ONLINE`,
tous les systèmes de fichiers montés). Le boot environment `avant-soustraction-geom-raid`
et le `GENERIC` packagé (qui embarque `geom_raid` en module) permettent le retour arrière.

Passe 20 : retrait du **vidage mémoire réseau** — `DEBUGNET` (API réseau allégée utilisable
en phase de panique) et `NETDUMP` (client `netdump(4)` envoyant le vidage du noyau vers un
serveur distant). Les vidages de la cible sont écrits **localement** (`dumpdev` sur la
partition de vidage) ; aucun serveur de collecte réseau n'est utilisé, et `NETGDB` n'était
pas activé. Effet : −80 504 o (−0,78 %) — dont l'essentiel en `.bss` (tampons statiques de
`debugnet`). Boot propre (`uname -i` → `MIRAI`, 0 erreur au `dmesg`, `vtnet0`/`lo0`, pool
ZFS monté ; `DDB`/`KDB` et le vidage local restent disponibles). Le boot environment
`avant-soustraction-netdump` et le `GENERIC` packagé (netdump inclus) permettent le retour
arrière.

Passe 21 : retrait des **extensions PCI sans usage** — `PCI_HP` (hotplug natif PCI-Express)
et `PCI_IOV` (SR-IOV, fonctions virtuelles). La cible est une VM QEMU dont les
périphériques (virtio) sont fixes et dont aucune carte n'expose de SR-IOV. Ce sont des
couches d'attache optionnelles du bus `pci` : gain modeste attendu. Effet : −8 016 o
(−0,08 %). Boot propre (`uname -i` → `MIRAI`, 0 erreur au `dmesg`, `vtnet0`/`lo0`, tous
les virtio détachés, pool ZFS monté). Le boot environment `avant-soustraction-pci-avance`
et le `GENERIC` packagé permettent le retour arrière.

Passe 22 : retrait du **délestage TLS du noyau** (`KERN_TLS`, kTLS). Cette option
(`std.arm64`) fait chiffrer par le noyau la partie symétrique de TLS (enregistrements TLS
traités en espace noyau, y compris via le moteur `ktls_ocf`) pour le compte des sockets.
La cible ne fait aucune terminaison TLS dans le noyau (pas de serveur TLS noyau, aucune
carte à délestage `cxgbe`). Sans `KERN_TLS`, `uipc_ktls.o` et `ktls_ocf.o` disparaissent.
Effet : −105 736 o (−1,03 %). Boot propre (`uname -i` → `MIRAI`, 0 erreur au `dmesg`,
`vtnet0`/`lo0`, pool ZFS monté). NE SONT PAS touchés : le framework `crypto` (requis par
ZFS via `crypto_os.c`), `armv8crypto`, la pile réseau, ni le TLS utilisateur (libssl). Le
boot environment `avant-soustraction-ktls` et le `GENERIC` packagé permettent le retour
arrière.

Passe 23 : retrait de la **comptabilité de ressources des prisons** — `RACCT` (cadre de
comptabilité par ressource), `RCTL` (limites de ressources, outil `rctl`) et
`RACCT_DEFAULT_TO_DISABLED` (réglage du défaut de `kern.racct.enable`). Ces options
(`std.arm64`) servent à mesurer et borner la consommation (CPU, mémoire, E/S, processus…)
d'une **prison** (`jail`) ; `RACCT` ajoute des champs de comptabilité à chaque objet
`proc`. Or `JAIL` n'est **pas** compilé sur la cible (absent de `config -x`, cf. passe 17
`VIMAGE`) et aucune prison n'y est utilisée : ce cadre est donc du code mort. Effet :
−30 008 o (−0,29 %) — gain modeste (surtout des champs et de la comptabilité, peu de code).
Boot propre (`uname -i` → `MIRAI`, 0 erreur au `dmesg`, `vtnet0`/`lo0`, pool ZFS monté,
`rctl` absent de façon cohérente). NE SONT PAS touchés : le noyau de base, la pile réseau,
ZFS, ni le mécanisme de récupération. Le boot environment `avant-soustraction-racct` et le
`GENERIC` packagé (RACCT/RCTL inclus) permettent le retour arrière si des prisons
redeviennent nécessaires.

Passe 24 : retrait de l'**audit de sécurité** (`AUDIT`). Ce cadre (hérité de TrustedBSD)
journalise les événements de sécurité (appels-système, authentifications, accès aux
objets) au format **BSM** et les exporte vers le démon `auditd` via `/dev/auditpipe`. La
cible n'exécute aucun `auditd`, ne collecte aucun flux BSM et ne définit aucune politique
d'audit : le cœur (`audit.c`), la sérialisation BSM (`bsm_*.c`) et le service
(`audit_worker`/`audit_pipe`/`audit_trigger`) sont du code mort à l'exécution. Sans
`AUDIT`, ces fichiers (`optional audit`) ne sont plus compilés ; les crochets des
appelants (`kern_descrip.c`, `coredump_vnode.c`, `kern_prot.c`, `kern_thread.c`) sont
compilés **hors** `#ifdef AUDIT` (donc disparaissent), et `audit_syscalls.c` (toujours
compilé) fournit ses **stubs** pour `audit`/`auditon`/`getaudit`/`setaudit`. Effet :
−177 976 o (−1,75 %). Boot propre (`uname -i` → `MIRAI`, 0 erreur au `dmesg`,
`vtnet0`/`lo0`, pool ZFS monté). NE SONT PAS touchés : le noyau de base, la pile réseau,
ZFS, ni le mécanisme de récupération. Le boot environment `avant-soustraction-audit` et le
`GENERIC` packagé (AUDIT inclus) permettent le retour arrière si l'audit redevient
nécessaire.

Passe 25 : retrait du **cadre MAC** (`MAC`, TrustedBSD Mandatory Access Control). Ce cadre
fournit les crochets qui permettent de charger des **politiques** de sécurité
(`mac_biba`, `mac_mls`, `mac_seeotheruids`, `mac_veriexec`…). Or **aucune politique MAC
n'est compilée** sur la cible (`config -x` n'en liste aucune) : le cadre seul, sans
politique, est **inerte** (les crochets parcourent une liste vide à chaque appel). Sans
`MAC`, les fichiers `optional mac` (`mac_framework.c`, `mac_cred.c`, `mac_vfs.c`,
`mac_inet.c`, `mac_process.c`, `mac_syscalls.c`-policies…) ne sont plus compilés ; les
appels `mac_*` des ~100 fichiers appelants sont compilés **hors** `#ifdef MAC` (donc
disparaissent), et `mac_syscalls.c` (toujours compilé, `standard`) fournit ses **stubs**
pour `__mac_get_*`/`__mac_set_*`/`mac_syscall`. Effet : −365 016 o (−3,66 %) — l'un des
plus gros gains unitaires récents. Boot propre (`uname -i` → `MIRAI`, 0 erreur au `dmesg`,
`vtnet0`/`lo0`, pool ZFS monté, tous les systèmes de fichiers montés). NE SONT PAS
touchés : le noyau de base, la pile réseau, ZFS, **l'isolation par identifiants**
(`uid`/`gid`, `priv(9)`), ni le mécanisme de récupération. Le boot environment
`avant-soustraction-mac` et le `GENERIC` packagé (MAC inclus) permettent le retour
arrière si une politique MAC (p. ex. `mac_veriexec`) redevient nécessaire.

Passe 26 : retrait de **`procfs`** (`PROCFS`), le système de fichiers historique monté sur
`/proc` (état des processus : `/proc/<pid>/{regs,mem,map,status,…}`). Il n'est **pas
monté** sur la cible (`mount` ne montre que ZFS, `devfs` et le FAT EFI), et les outils de
la base n'en dépendent plus : `ps`/`top`/`fstat` passent par `kvm(3)`/`sysctl`, `procstat`
par `libprocstat`. Sans `PROCFS`, les fichiers `fs/procfs/*.c` (`optional procfs`) ne sont
plus compilés (vérifié : aucun objet `fs/procfs/` dans `$OBJDIR`, `config -x` sans
`PROCFS`). Effet : −2 104 o (−0,02 %) — gain faible car `procfs` est un petit système de
fichiers (l'essentiel de son empreinte n'apparaît qu'avec l'info de debug). `PSEUDOFS`
est **conservé** à ce stade (socle du montage pseudo-fs) ; il sera retiré à la passe 49.
Boot propre
(`uname -i` → `MIRAI`, 0 erreur au `dmesg`, `vtnet0`/`lo0`, pool ZFS monté). NE SONT PAS
touchés : ZFS, `devfs`, `MSDOSFS`, ni le mécanisme de récupération. Le boot environment
`avant-soustraction-procfs` et le `GENERIC` packagé (PROCFS inclus) permettent le retour
arrière.

Passe 27 : retrait des **fonctions UFS optionnelles** non utilisées — quotas (`QUOTA`),
journalisation `gjournal` (`UFS_GJOURNAL`), ACL POSIX en inode (`UFS_ACL`) et index des
grands répertoires (`UFS_DIRHASH`). La cible monte **ZFS** en racine (et le FAT EFI) ;
UFS/FFS n'est conservé que comme repli. Aucun de ces quatre mécanismes n'est sollicité :
pas de quota sur ZFS, pas de `gjournal`, et **ZFS utilise sa propre implémentation d'ACL**
(`zfs_acl.c`), indépendante du `#ifdef UFS_ACL`. Vérifié : tous les consommateurs de ces
symboles sont internes à `ufs/` ou à NFS/ext2fs (non compilés). Effet : −79 584 o
(−0,83 %). Boot propre (`uname -i` → `MIRAI`, 0 erreur au `dmesg`, `vtnet0`/`lo0`, pool
ZFS monté, système de fichiers intègres). NE SONT PAS touchés : ZFS et ses ACL, `devfs`,
`MSDOSFS`, le code UFS/FFS de **base** (repli `md`), ni le mécanisme de récupération. Le
boot environment `avant-soustraction-ufs-opts` et le `GENERIC` packagé permettent le
retour arrière.

Passe 28 : retrait des **framebuffers non utilisés** `vt_efifb` (framebuffer EFI/UEFI) et
`vt_simplefb` (framebuffer « simple » issu du device-tree), tous deux activés par
`std.dev`. Sur la cible, le `dmesg` montre sans ambiguïté que la console virtuelle `vt`
est fournie par `virtio_gpu` : « `VT: init without driver.` » puis
« `VT: initialize with new VT driver "virtio_gpu".` ». Ni `vt_efifb` (démarrage QEMU
`virt` sans GOP/UEFI) ni `vt_simplefb` (aucun nœud `simple-framebuffer` dans le
device-tree) ne sont donc attachés. Vérifié : `config -x` ne contient plus ni `vt_efifb`
ni `vt_simplefb` ; `kldstat` n'en montre aucune trace ; le VT reste piloté par
`virtio_gpu`. Effet : −400 o (−0,004 %) — gain marginal, ces deux pilotes de trame étant
très petits. Boot propre (`uname -i` → `MIRAI`, 0 erreur au `dmesg`, `vtnet0`/`lo0`, pool
ZFS monté avec ses 11 points de montage). NE SONT PAS touchés : `vt` (console),
`kbdmux`, `sysmouse`, `virtio_gpu`, le chargeur, ni le mécanisme de récupération. Le boot
environment `avant-soustraction-framebuffer` et le `GENERIC` packagé permettent le retour
arrière.

Passe 29 : retrait du framework **`iflib`**. `iflib` est le socle commun aux pilotes de
NIC PCI/PCIe récents (anneaux de files, gestion des descripteurs, interopération `ifnet`).
Il devenait **orphelin** : tous ses consommateurs (`em`, `ix`, `ice`, `enic`, `bnxt`,
`igc`, `ixl`, `oce`, `vmx`…) avaient déjà été retirés aux passes 3, 5 et 8, et le seul
réseau de la cible — virtio-net (`vtnet`) — ne s'appuie pas dessus. Vérifié : dans
`sys/conf/files`, `iflib` n'apparaît que comme dépendance de pilotes déjà `nodevice` ;
aucun pilote compilé n'inclut `dev/iflib/iflib.h` ; `config -x` du noyau reconstruit ne
contient plus `iflib`. Effet : −27 368 o (−0,29 %), la suppression des fichiers
`dev/iflib/*` retirant la totalité du framework. Boot propre (`uname -i` → `MIRAI`, 0
erreur au `dmesg`, `vtnet0`/`lo0`, pool ZFS monté). NE SONT PAS touchés : `ether`/`vlan`
(`ifnet` de base), `bpf` (requis par DHCP), `virtio`/`vtnet`, la pile réseau, ni le
mécanisme de récupération. Le boot environment `avant-soustraction-iflib` et le `GENERIC`
packagé permettent le retour arrière.

Passe 30 : retrait du **bus I2C embarqué** (`iicbus` et `iic`). Ce sont les bus des
périphériques *intégrés* des plateformes SoC (device-tree), par opposition à un bus
ACPI/PCI. La cible QEMU aarch64 « virt » s'énumère **exclusivement** par ACPI + PCI : le
`dmesg` ne montre aucun attachement `iic`, aucun nœud ACPI ne décrit de contrôleur I2C, et
les périphériques qui l'utilisaient (capteurs, EEPROM `icee`, multiplexeur `iicmux`) ont
été retirés aux passes 6 et 7. Effet : −73 152 o (−0,77 %), le framework `dev/iicbus/*`
comportant plusieurs fichiers (bus, `iiconf`, `iic_recover_bus`). Boot propre (`uname -i` →
`MIRAI`, 0 erreur au `dmesg`, `vtnet0`/`lo0`, pool ZFS monté). NE SONT PAS touchés :
`acpi`, `pci`, `uart`, `usb`/`xhci`, `virtio`, ZFS, le réseau ni le mécanisme de
récupération. Le boot environment `avant-soustraction-plateforme` et le `GENERIC` packagé
permettent le retour arrière.

Passe 30 (suite, éléments écartés) : lors de la préparation de cette passe, `clk`, `phy`,
`regulator` et `gpio` — qui semblaient également retirables (aucun attachement au
`dmesg`) — se sont révélés **non retirables** : leur retrait casse le **lien du noyau**,
car des pilotes compilés les référencent (`generic_xhci_fdt.c` → `phy_get` ; des pilotes
FDT/ACPI → `clk_*`, `regulator_*`, `gpio_pin_*`). Le framework `fdt` étant `standard` sur
arm64, ces quatre-là restent dans `MIRAI` (voir « Éléments examinés mais non retenus »).
Seul le sous-ensemble `iicbus`/`iic`, vérifié sans consommateur compilé, a été retenu.

Passe 31 : retrait de deux **modes d'amorçage alternatifs** non utilisés par la cible :
`MD_ROOT` (monter la racine depuis une image préchargée sur disque mémoire `md(4)`) et
`LINUX_BOOT_ABI` (amorçage via la commande `booti` d'U-Boot, image au format arm64-boot).
La cible démarre en réalité depuis un disque virtio-blk `vtbd0` par le chargeur FreeBSD,
la racine ZFS étant montée via `vfs.root.mountfrom` = `zfs:zroot/ROOT/default` ; aucun
U-Boot n'intervient. Vérifié : `MD_ROOT` n'apparaît que dans `dev/md/md.c` (blocs `#ifdef
MD_ROOT`), `LINUX_BOOT_ABI` que dans `arm64/arm64/machdep_boot.c` et `locore.S` (blocs
`#if defined(LINUX_BOOT_ABI) …`). Effet : −144 o (−0,002 %) — gain très faible, ces deux
options ne gardant que de courts chemins d'amorçage. Boot propre (`uname -i` → `MIRAI`, 0
erreur au `dmesg`, `vtnet0`/`lo0`, pool ZFS monté). NE SONT PAS touchés : `device md`
(disque mémoire normal), ZFS, `virtio_blk`, le chargeur, la console ni le mécanisme de
récupération. Le boot environment `avant-soustraction-amorcage` et le `GENERIC` packagé
permettent le retour arrière.

Passe 32 : retrait du framework d'**extensibilité TCP** `TCP_HHOOK` (hhook(9)). Il ouvre
des points d'entrée (« est_in »/« est_out ») auxquels des greffons externes s'attachent
pour observer ou influencer les connexions TCP établies. Aucun consommateur n'est compilé
sur la cible : les modules de contrôle de congestion « khelp » qui s'y branchent
(`cc_cdg`/`cc_chd`/`cc_hd`/`cc_vegas`, `h_ertt`) sont des modules (`optional … tcp_hhook`)
absents du noyau ; le seul CC compilé, CUBIC, ne dépend pas de hhook. Vérifié : toutes les
références à `TCP_HHOOK` (`netinet/tcp_var.h`, `tcp_subr.c`, `tcp_input.c`, `tcp_output.c`,
`tcp_stacks/*`) sont sous `#ifdef TCP_HHOOK`. Effet : −160 o (−0,002 %) — gain faible, le
mécanisme ne représentant que des points de branchement. Boot propre (`uname -i` → `MIRAI`,
0 erreur au `dmesg`, `vtnet0`/`lo0`, pool ZFS monté). NE SONT PAS touchés : la pile TCP/IP
(`INET`/`INET6`), CUBIC, `vtnet`, le réseau ni le mécanisme de récupération. Le boot
environment `avant-soustraction-tcphhook` et le `GENERIC` packagé permettent le retour
arrière.

### Passe 33 — support NUMA (`NUMA`)

Passe 33 : retrait du support **Non-Uniform Memory Architecture** (`NUMA`). Cette option
découpe la mémoire en *domaines* (`vm_ndomains`), rattache chaque segment physique à un
domaine (`vm_phys_segs[].domain`), sélectionne les politiques d'allocation par domaine et
lit les *Proximity Domains* ACPI (SRAT / méthode `_PXM`). Sur la cible QEMU `virt`
(aarch64), le firmware n'expose qu'**un seul** domaine : `vm.ndomains` vaut 1 et tout le
code NUMA est inerte (vérifié après boot : `sysctl vm.ndomains` → 1). Contrôle des
consommateurs compilés : toutes les références sont sous `#ifdef NUMA`, avec un repli
`#else`/`#ifndef NUMA` là où c'est nécessaire (`vm/vm_domainset.c`, `vm/uma_core.c`), et
`vm_ndomains` reste déclaré **inconditionnellement** (`vm/vm.h`). Les autres occurrences
(`amd64/*`, `dev/cxgbe`, `dev/mlx5`, `dev/wg`, `net/iflib.c`, `kern/uipc_ktls.c`,
`net/ieee8023ad_lacp.c`) ne sont pas compilées dans `MIRAI`. Effet : −608 o (−0,006 %) —
gain faible, l'essentiel du coût vivant dans `UMA`/`vm_phys` dont les branches NUMA ne
représentent que quelques centaines d'octets de code inerte. Boot propre (`uname -i` →
`MIRAI`, 0 erreur au `dmesg`, `vtnet0`/`lo0`, 11 points de montage ZFS). NE SONT PAS
touchés : l'allocation mémoire, `UMA`, la pagination, l'ACPI (`acpi_iort.c`/`acpi.c`
gardent leur chemin mono-domaine) ni le SMP. Le boot environment `avant-soustraction-numa`
et le `GENERIC` packagé permettent le retour arrière.

### Passe 34 — vidage mémoire chiffré (`EKCD`)

Passe 34 : retrait du **chiffrement des vidages mémoire** (`EKCD`, *Encrypted Kernel Crash
Dumps*). Cette option ajoute une saisie de phrase de passe au `ddb`, la dérivation d'une
clé et le chiffrement des blocs lors d'un `dump`/`textdump`, afin qu'un vidage ne soit pas
exploitable en clair. Sur un noyau de **développement en VM**, ce chiffrement n'est pas
utilisé : les vidages (rares, produits lors d'un diagnostic) restent confinés au disque de
la VM locale. Contrôle des consommateurs compilés : les seules références sont dans
`kern/kern_shutdown.c`, toutes sous `#ifdef EKCD` (les occurrences dans
`ddb/db_textdump.c` ne sont que des commentaires — non compilées). Effet : −528 o
(−0,006 %). Boot propre (`uname -i` → `MIRAI`, 0 erreur au `dmesg`, `vtnet0`/`lo0`,
11 points de montage ZFS). NE SONT PAS touchés : le mécanisme de vidage (`dumpon`,
`textdump`, noyau de secours) ni la récupération. Le boot environment
`avant-soustraction-ekcd` et le `GENERIC` packagé permettent le retour arrière.

### Passe 35 — discipline PPS (`PPS_SYNC`)

Passe 35 : retrait de la **discipline noyau du signal PPS** (`PPS_SYNC`, *Pulse Per
Second*). Cette option permet d'injecter un front matériel (typiquement issu d'un
récepteur GPS) dans la boucle de temps via `hardpps()`, pour asservir l'horloge bien plus
finement que ne le fait NTP seul. La cible QEMU `virt` n'expose **aucune** source PPS
(pas de `device pps` — `optional pps`, `dev/ppbus/pps.c` — dans `MIRAI`), et une horloge de
développement n'a pas besoin d'asservissement sub-microseconde. Contrôle des consommateurs
compilés : toutes les références (`kern/kern_ntptime.c`, `kern/kern_tc.c`) sont sous
`#ifdef PPS_SYNC`. Effet : −1 136 o (−0,012 %). Boot propre (`uname -i` → `MIRAI`,
0 erreur au `dmesg`, `vtnet0`/`lo0`, 11 points de montage ZFS). NE SONT PAS touchés : NTP
(`ntp_adjtime`), la boucle de temps (`kern_tc.c`), les compteurs matériels ni la
synchronisation à l'amorçage. Le boot environment `avant-soustraction-pps` et le `GENERIC`
packagé permettent le retour arrière.

### Passe 36 — chaînes de messages d'erreur étendus (`EXTERR_STRINGS`)

Passe 36 : retrait des **chaînes de messages d'erreur étendus** (`EXTERR_STRINGS`). Le
cadre « extended error » de FreeBSD 15.1 (`sys/exterrvar.h`) attache à chaque erreur, en
plus du `errno`, une **catégorie**, des paramètres et — sous cette option — une
**description lisible** (`SET_ERROR_MSG(mmsg)` → `mmsg`). Sans l'option, la macro vaut
`NULL` : le **cadre** reste entièrement fonctionnel (codes, catégories, `kexterr`,
remontée vers l'utilisateur via `ktrexterr`), seules les chaînes libellés embarquées
disparaissent. Sur un noyau de dev, ces libellés sont superflus (les messages se lisent
directement dans les sources). Contrôle des consommateurs compilés : la seule référence
est `sys/exterrvar.h` (définition de macro unique, aucun `#ifdef` de code fonctionnel
ailleurs). Effet : −4 096 o (−0,043 %) — gain net, symbole d'une table de chaînes
constantes retirée. Boot propre (`uname -i` → `MIRAI`, 0 erreur au `dmesg`,
`vtnet0`/`lo0`, 11 points de montage ZFS). NE SONT PAS touchés : le cadre `exterr`, la
gestion d'erreurs, `errno`, la journalisation ni la récupération. Le boot environment
`avant-soustraction-exterr` et le `GENERIC` packagé permettent le retour arrière.

### Passe 37 — capture de piles noyau `stack(9)` (`STACK`)

Passe 37 : retrait du cadre **stack(9)** (`STACK`). Il fournit `stack_create`/
`stack_save`/`stack_print` : capture et impression de piles d'appel noyau par les
sous-systèmes de **diagnostic** — `WITNESS`, `DDB`/`KDB`, `sleepqueue` (turnstiles), le
raccourci `^T` (`tty_info`), `fail(9)`, `UMA` sous `INVARIANTS`. Sur le noyau de
**production** `MIRAI`, aucun de ces consommateurs n'est compilé : `WITNESS`, `DDB` et
`INVARIANTS` vivent exclusivement dans `MIRAI_DEBUG` (règle 4 « séparer debug et
production »). Contrôle des consommateurs compilés : toutes les références
(`kern/subr_sleepqueue.c`, `kern/kern_proc.c`, `kern/subr_kdb.c`, `kern/tty_info.c`,
`kern/kern_fail.c`, `vm/uma_core.c`, `sys/sleepqueue.h`) sont sous `#ifdef STACK` (ou
`#if defined(STACK) || defined(DDB)`). Effet : −1 328 o (−0,014 %). Boot propre
(`uname -i` → `MIRAI`, 0 erreur au `dmesg`, `vtnet0`/`lo0`, 11 points de montage ZFS). NE
SONT PAS touchés : `KDB` (toujours présent), la pile noyau elle-même, le crash dump,
DTrace (`KDTRACE_HOOKS`) ni la récupération. Le boot environment
`avant-soustraction-stack` et le `GENERIC` packagé permettent le retour arrière.

### Passe 38 — limitation de débit TX TCP (`RATELIMIT`)

Passe 38 : retrait de l'option **`RATELIMIT`** (limitation de débit TX de la pile TCP).
Elle embarque `netinet/tcp_ratelimit.c` — tables de débits par interface, recherche du débit
matériel le plus proche (`tcp_find_suitable_rate`) et arbre `net.inet.tcp.rl` — et ajoute
des champs de débit à `struct inpcb` (`#ifdef RATELIMIT`). Elle est **héritée de
`std.azure`** (famille *Microsoft Azure*, incluse par `GENERIC`), au même titre que
`KERN_TLS` retiré en passe 22 : la cible est QEMU « virt », pas Azure. Le NIC y est
**virtio-net** (`vtnet0`), qui n'annonce **pas** la capacité de limitation matérielle
(`IFCAP_TXRTLMT`) : tout le code de délestage/pacing matériel est inerte. Contrôle des
consommateurs compilés : `rack`/`bbr` — les seuls stacks TCP qui exploitent ces tables de
débits — ne sont **pas** compilés (`optional … tcp_rack`/`tcp_bbr`) ; les seules références
(`netinet/in_pcb.c`, `netinet/ip_output.c`) sont sous `#ifdef RATELIMIT`, et
`netinet/tcp_ratelimit.h` fournit des **stubs inline** quand l'option est absente
(« Do nothing if RATELIMIT is not defined »). Effet : −13 000 o (−0,138 %) — le fichier
`tcp_ratelimit.c` (`optional ratelimit`) n'est plus compilé, les champs de débit d'`inpcb`
disparaissent et le message d'amorçage « TCP_ratelimit: Is now initialized » s'efface. Boot
propre (`uname -i` → `MIRAI`, 0 erreur au `dmesg`, `vtnet0`/`lo0`, 11 points de montage
ZFS). NE SONT PAS touchés : la pile TCP/IP (`INET`/`INET6`), CUBIC, le *pacing* logiciel du
stack TCP par défaut, `vtnet`/`iflib` ni la récupération. Le boot environment
`avant-soustraction-ratelimit` et le `GENERIC` packagé permettent le retour arrière.

### Passe 39 — contournements d'errata CPU Cavium ThunderX (`THUNDERX_PASS_1_1_ERRATA`)

Passe 39 : retrait de l'option **`THUNDERX_PASS_1_1_ERRATA`** (héritée de `std.cavium`).
Elle active les contournements d'errata **matériels** des CPU **Cavium ThunderX**
(pass 1.0/1.1) via la macro `CPU_MATCH_ERRATA_CAVIUM_THUNDERX_1_1`. La cible n'embarque
**aucun** CPU Cavium : QEMU/HVF expose un cœur ARM « virt » (et, en natif, un cœur Apple
Silicon). Sans l'option, `arm64/include/cpu.h` définit la macro à la **constante `0`** ;
les deux seuls sites compilés deviennent donc du **code mort** éliminé à la compilation :
l'avertissement « WARNING: ThunderX Pass 1.1 detected » (et sa chaîne) dans
`arm64/arm64/identcpu.c`, et le contournement des erratum GICv3 22978/23154 dans
`arm64/arm64/gic_v3.c` (séquence `nop`×9 + `mrs ICC_IAR1_EL1` + `dsb sy` dans le **chemin
d'acquittement d'interruption**, remplacée par la lecture normale d'`IAR1`). Les autres
références (`arm64/cavium/thunder_pcie_*.c`) sont `optional` sur `SOC_CAVM_THUNDERX`, déjà
retiré avec la famille des plateformes SoC : elles ne sont pas compilées. Effet mesuré :
**+8 o (0,000 %)** — impact **taille neutre** (le code mort retiré, chaîne d'avertissement
comprise, est compensé par le réalignement des sections) ; le bénéfice est **qualitatif**
(chemin d'interruption GICv3 allégé de la séquence d'errata inutile sur la cible). Boot
propre (`uname -i` → `MIRAI`, 0 erreur au `dmesg`, `vtnet0`/`lo0`, 11 points de montage
ZFS, aucune mention « ThunderX » au `dmesg`). NE SONT PAS touchés : le support **GICv3**
lui-même, la détection de CPU (`identcpu`) ni aucun autre errata. Le boot environment
`avant-soustraction-thunderx` et le `GENERIC` packagé permettent le retour arrière.

### Passe 40 — couche de compatibilité Linux (LinuxKPI) orpheline (`COMPAT_LINUXKPI`)

Passe 40 : retrait de **`COMPAT_LINUXKPI`**, l'émulation de l'API interne du noyau Linux
(`compat/linuxkpi/common/src/linux_*.c`, ≈30 objets : kthreads, kobjects, slab,
workqueues, `sk_buff`, IDR/xarray, RCU, hrtimer, tasklets, shims PCI/USB/ACPI…). C'est
l'infrastructure commune des **pilotes Linux portés** (DRM, Wi-Fi `iwlwifi`/`rtw88`/
`rtw89`/`mt76`, `mlx5`) — héritée ici de `std.azure:7`, comme `KERN_TLS` (passe 22) et
`RATELIMIT` (passe 38). La cible n'en héberge **aucun** consommateur : aucun pilote DRM
n'est compilé (la couche graphique externe `drm-kmod` n'appartient pas au noyau de base),
les pilotes Wi-Fi Linux sont `optional … wlan` et la famille 802.11 a été retirée
(passe 21), `mlx5`/`mlxfw` ont été retirés avec les NIC filaires non-virtio (passe 5), et
`dev/iicbus/*`/`dev/backlight/*` (déclarés `… | compat_linuxkpi`) ne sont plus compilés
(`iicbus` retiré en passe 30, `backlight` absent). Vérifié sur les sources `releng/15.1` :
**aucun** fichier compilé n'inclut un en-tête LinuxKPI (`grep -rl "#include <linuxkpi/"`
ne renvoie rien hors `compat/linuxkpi` lui-même), et `config -x` ne contient ni `drm`, ni
`iwl`, ni `rtw`, ni `mt76`, ni `ath`. **Correction** d'une justification antérieure : la
passe 16 avait conservé cette option en la croyant « requise par le pilote DRM
`virtio_gpu`/VT » ; or `virtio_gpu` (`dev/virtio/gpu/virtio_gpu.c`) est un pilote `vt`
**natif** (il inclut `dev/vt/vt.h`/`vt_fb.h`/`fb_if.h`, pas LinuxKPI). Effet mesuré :
**−310 992 o (−3,30 %)** — le plus gros gain depuis la passe 5, par suppression de ≈30
objets `linux_*.o` et des quelques `dev/iicbus/*` tirés par le `| compat_linuxkpi`. Boot
propre (`uname -i` → `MIRAI`, 0 erreur au `dmesg`, `vtnet0`/`lo0`, 11 points de montage
ZFS, option absente de `config -x` : 61 → 60 `options`). NE SONT PAS touchés : **OpenZFS**
(qui embarque ses **propres** en-têtes de compatibilité Linux, `os/linux/*`, indépendants
de LinuxKPI), la console `vt`/`virtio_gpu`, la pile réseau, `uart`/`usb`/`virtio`, ni la
récupération. Le boot environment `avant-soustraction-linuxkpi` et le `GENERIC` packagé
permettent le retour arrière.

### Passe 41 — routage avancé inutilisé (`ROUTE_MPATH`, `FIB_ALGO`)

Passe 41 : retrait de deux options de **routage avancé**, activées par `std.arm64:17-18`,
sans usage sur la cible — dont la table de routage se limite à `vtnet0`/`lo0` et à une
route par défaut. **`ROUTE_MPATH`** (routage multipath : plusieurs nexthops par route,
groupes de nexthops `nhgrp`, sélection pondérée par `flowid`, `NET_RT_NHGRP`) compile
`net/route/nhgrp.c` + `nhgrp_ctl.c` et des branches dans `route_ctl.c`/`rtsock.c`/
`nhop.c`/`in_pcb.c`/`nd6.c`… ; **`FIB_ALGO`** (FIB modulaire, algorithmes enfichables type
DXR) compile `net/route/fib_algo.c`, `netinet/in_fib_algo.c`, `netinet6/in6_fib_algo.c`
et les branches `#ifdef FIB_ALGO` de `route_tables.c`/`in_fib.c`/`in6_fib.c` — ces deux
derniers fournissent un **repli `#ifndef FIB_ALGO`** qui interroge directement le RIB
(`rib_lookup`). Vérifié : chaque symbole de `nhgrp`/`fib_algo` n'est référencé que sous le
même `#ifdef` que celui qui le définit (`destroy_ctl`/`nhop_ref_any` ont un `#else` sans
multipath ; `nhgrp_dump_sysctl` → `ENOTSUP`), et la recherche de route de repli couvre
`INET`/`INET6`. Effet mesuré : **−17 800 o (−0,196 %)**. Boot propre (`uname -i` → `MIRAI`,
0 erreur au `dmesg`, `vtnet0`/`lo0`, 11 points de montage ZFS, options absentes de
`config -x`) et **route par défaut toujours présente** (`netstat -rn`). NE SONT PAS
touchés : la pile de routage de base (`net/route.c`, `net/route/route_ctl.c`, le RIB),
`INET`/`INET6`, `vtnet`/`iflib`, le cache de routes, ni la récupération. Le boot
environment `avant-soustraction-routage` et le `GENERIC` packagé permettent le retour
arrière.

### Passe 42 — décompression XZ intégrée orpheline (`device xz`)

Passe 42 : retrait de **`device xz`**, un décodeur **XZ/LZMA2 embarqué dans le noyau**
(`dev/xz/xz_mod.c` + `contrib/xz-embedded/…`, 6 fichiers), hérité de `std.azure:8` — comme
`KERN_TLS` (passe 22), `RATELIMIT` (passe 38) et `COMPAT_LINUXKPI` (passe 40). Son
interface `xz_dec_*` n'a que deux clients, tous deux absents de la cible :
`dev/mlxfw/mlxfw_mfa2.c` (firmwares mlx5, retiré avec les NIC filaires non-virtio, passe 5)
et `geom/uzip/g_uzip_lzma.c` (images UZIP, jamais compilé — l'option `geom_uzip` est
absente de la configuration). Vérifié par `grep` sur `releng/15.1` : **aucun** autre fichier
compilé n'appelle `xz_dec_*`/`XZ_DEC*`. Effet mesuré : **−6 984 o (−0,077 %)** — le décodeur
`xz-embedded` étant optimisé pour l'empreinte, le gain reste modeste. Boot propre
(`uname -i` → `MIRAI`, 0 erreur au `dmesg`, `vtnet0`/`lo0`, 11 points de montage ZFS,
`device xz` absent de `config -x`). NE SONT PAS touchés : la décompression XZ du
**chargeur** (`loader.efi`, côté EFI, indépendante du noyau), OpenZFS (compressions
LZ4/ZSTD/gzip propres) et `gzio`/`ZSTDIO` (décompression gzip/zstd du noyau lui-même). Le
boot environment `avant-soustraction-xz` et le `GENERIC` packagé permettent le retour
arrière.

### Passe 43 — extension temps-réel POSIX P1003.1B orpheline (`_KPOSIX_PRIORITY_SCHEDULING`)

Passe 43 : retrait de **`_KPOSIX_PRIORITY_SCHEDULING`**, qui active les « POSIX
P1003.1B real-time extensions » (source `std.arm64:55`, déclaration `conf/options:255`
→ `opt_posix.h`). L'option ne pilote que deux fichiers, tous deux propres :

- `kern/ksched.c` (`optional _kposix_priority_scheduling`, `conf/files:3821`) —
  implémentation souple temps-réel bâtie sur `rtprio` ; son retrait ôte `ksched.o` du
  lien et supprime le nœud `kern.features.kposix_priority_scheduling` ;
- `kern/p1003_1b.c` (`standard`, `conf/files:3909`) — bascule sur sa branche
  `#if !defined(…)` (stubs) au lieu du `#else` (implémentation réelle appelant
  `ksched_*`). Le fichier **reste compilé** : la table d'appels `sched_*` et le
  `SYSINIT(p31b)` demeurent, les fonctions renvoient simplement `ENOSYS` (via
  `syscall_not_present`). Aucune rupture d'ABI.

Vérifié par `grep` sur `releng/15.1` : la macro n'apparaît **que** dans `opt_posix`,
`sys/sys/posix4.h` (bloc KSCHED, sans autre consommateur que `p1003_1b.c`) et
`p1003_1b.c` ; les occurrences `KQ_TASKSCHED` de `kern_event.c`/`eventvar.h` sont sans
rapport. Effet mesuré : **−1 216 o (−0,013 %)** — gain modeste, `ksched.c` n'étant
qu'une fine surcouche sur `rtprio` (l'essentiel des ~68 Ko de `ksched.o` est du debug
DWARF). Boot propre (`uname -i` → `MIRAI`, 0 erreur au `dmesg`, `vtnet0`/`lo0`,
11 points de montage ZFS, option absente de `config -x`, 58 → 57 `options`). Ce retrait
est aligné sur le **principe 5** du projet (« rien de temps-réel critique dans la BEAM
standard ») : ni la supervision BEAM, ni le bureau n'utilisent la planification
temps-réel POSIX. NE SONT PAS touchés : `rtprio` (syscall distinct, `kern_resource.c`),
le planificateur de threads de base (`sched_*` noyau, `kern_switch.c`/`sched_ule.c`),
les timers POSIX (`ktimer_*`, `kern_time.c`) et les sémaphores/mqueues
(`uipc_sem.c`/`uipc_mqueue.c`, options distinctes). Le boot environment
`avant-soustraction-posix-sched` et le `GENERIC` packagé permettent le retour arrière.

### Passe 44 — pseudo-interface réseau 802.1Q absente de la cible (`device vlan`)

Passe 44 : retrait de **`device vlan`** (source `std.dev:59`, fichier `net/if_vlan.c`
— `conf/files:4219` `optional vlan`, 2 602 lignes), la **pseudo-interface 802.1Q** (et
QinQ) qui découpe une interface physique en sous-interfaces par identifiant de VLAN avec
commutation matérielle optionnelle (`IFCAP_VLAN_HW*`). La cible ne s'en sert pas : elle
ne dispose que d'un NIC virtio-net (`vtnet0`) et d'une seule adresse, sans hiérarchie de
VLAN.

Vérifié par `grep` sur `releng/15.1` : **aucun** fichier compilé n'appelle un symbole
défini par `net/if_vlan.c`. Les seuls points de contact sont les **événements**
`vlan_config`/`vlan_unconfig`, déjà **déclarés** dans `net/if_vlan_var.h` (≈171-172) :
`iflib.c` (`iflib_vlan_register`) et `if_vtnet.c` (`vtnet_register_vlan`) continuent de
s'y enregistrer ; sans `if_vlan.c`, l'événement n'est simplement **jamais déclenché**
(aucune interface VLAN à configurer), sans erreur de lien. Le reste des références
(`VLAN_CAPABILITIES`, `IFCAP_VLAN_*`, `M_VLANTAG`, `ETHER_VLAN_ENCAP_LEN`) sont des
**macros** d'en-tête, et les filtres VLAN matériels de `vtnet` sont indépendants du
pseudo-pilote.

Effet mesuré : **−68 272 o (−0,752 %)** (`text` −15 012 o). Boot propre (`uname -i` →
`MIRAI`, 0 erreur au `dmesg`, `vtnet0`/`lo0`, **`vtnet0` conserve son adresse IPv4**,
11 points de montage ZFS, `device vlan` absent de `config -x`, 40 → 39 `device`). NE
SONT PAS touchés : `vtnet`/`iflib`, `if_bridge`/`if_lagg` (non compilés), la pile
`ethersubr` (qui gère déjà les trames étiquetées via `M_VLANTAG`). Le boot environment
`avant-soustraction-vlan` et le `GENERIC` packagé permettent le retour arrière.

### Passe 45 — générateur aléatoire matériel Armv8.5 RNDR non exposé par la cible (`device armv8_rng`)

Passe 45 : retrait de **`device armv8_rng`** (source `std.dev:56`, `# Armv8.5 rndr RNG`),
qui compile `dev/random/armv8rng.c` (`conf/files.arm64:445`, `optional armv8_rng
!random_loadable`) — une **source d'entropie** branchée sur l'instruction `RNDR`
d'Armv8.5. Le pilote s'enregistre auprès du cadre aléatoire (`random_source`
`RANDOM_PURE_ARMV8`) et reste inerte tant que le CPU n'expose pas
`ID_AA64ISAR0_EL1.RNDR`.

La cible est dans ce cas : **QEMU n'annonce pas RNDR**, aucun `armv8_rng0` ne
s'attache au boot (le `dmesg` ne montre, pour l'aléa, que `vtrnd0` / « VirtIO Entropy
Adapter »). Vérifié par `grep` sur `releng/15.1` : **aucun** fichier compilé n'appelle un
symbole défini par `armv8rng.c`. Les seules occurrences de `RANDOM_PURE_ARMV8` hors du
pilote sont une **valeur d'énumération** (`sys/random.h:103`) et ses tables de noms
(`random_harvestq.c:676`, `fx_pool.c:203`), indépendantes du pilote. Le retrait ôte donc
`random_armv8_rndr`, `random_rndr_read` et `rndr_mod` du lien, sans toucher l'énumération
(les trois `id_aa64*_rndr` restants viennent de l'identification CPU, `identcpu.c`, et
sont sans rapport).

Effet mesuré : **−888 o (−0,010 %)** — gain modeste, `armv8rng.c` n'étant qu'un petit
pilote de source. Boot propre (`uname -i` → `MIRAI`, 0 erreur au `dmesg`,
`vtnet0`/`lo0`, `vtnet0` conserve son adresse IPv4, 11 points de montage ZFS,
`device armv8_rng` absent de `config -x`, 39 → 38 `device`). La qualité de l'aléa n'est
pas affectée : le noyau conserve `virtio-rng` (`vtrnd0`), le TRNG SMCCC (`trng_smccc`)
et la source logicielle Fortuna/`prng`. NE SONT PAS touchés : le cadre aléatoire
(`randomdev.c`/`random_harvestq.c`/Fortuna), `armv8crypto` (`armv8crypto0`,
AES-CBC/XTS/GCM, requis par ZFS), `virtio-rng`, ni la récupération. Le boot environment
`avant-soustraction-armv8-rng` et le `GENERIC` packagé permettent le retour arrière.

### Passe 46 — schéma de partitionnement hérité « disklabel BSD » non utilisé par la cible (`GEOM_PART_BSD`)

Passe 46 : retrait de **`options GEOM_PART_BSD`** (héritée de `DEFAULTS:11`,
déclaration `conf/options:128` → `opt_geom.h`), qui compile le **schéma de
partitionnement disklabel BSD** — l'ancien format de table de partitions FreeBSD,
antérieur à GPT : `geom/part/g_part_bsd.c` (`optional geom_part_bsd`,
`conf/files:3739`) et son encodeur `geom/geom_bsd_enc.c` (`conf/files:3705`).

La cible n'utilise **que GPT** : `gpart show` ne présente qu'une table `GPT`
(`efi`, `freebsd-swap`, `freebsd-zfs`), la racine est ZFS (`zroot/ROOT/default`) et la
seule autre partition montée est la FAT EFI (`/dev/gpt/efiboot0`, `msdosfs`). Aucun
disque à disklabel n'est présent.

Vérifié par `grep` sur `releng/15.1` : les schémas de partitionnement
**s'auto-enregistrent** (`G_PART_SCHEME_DECLARE` → `g_part_register` dans
`geom/part/g_part.c`), il n'existe donc **aucun appel direct** aux symboles de
`g_part_bsd.c`. Le retrait ôte `g_part_bsd.c`/`geom_bsd_enc.c` du lien ainsi que son
`SYSINIT` (`g_part_bsdmodule_sys_init`) ; les autres utilisateurs d'`opt_geom.h`
(`geom_disk.c`, `g_label.c`, `g_uzip.c`, `g_part_ebr.c`) ne dépendent pas de
`GEOM_PART_BSD`.

Effet mesuré : **−2 192 o (−0,024 %)** (`text` −4 774 o). Boot propre (`uname -i` →
`MIRAI`, 0 erreur au `dmesg`, `vtnet0`/`lo0`, `vtnet0` conserve son adresse IPv4,
11 points de montage ZFS, `GEOM_PART_BSD` absent de `config -x`, 57 → 56 `options`,
symboles `g_part_bsd` hors du noyau, `gpart show`/`gpart list` toujours fonctionnels —
schéma `GPT`). NE SONT PAS touchés : `GEOM_PART_GPT` (le découpage réel de la cible),
`GEOM_PART_MBR` (conservé pour la lecture de supports amovibles au format DOS, utile
au diagnostic et à la récupération), `GEOM_LABEL` (alias `/dev/gpt/*`), ZFS, la pile
bloc (`GEOM`) de base, ni le mécanisme de récupération. Le boot environment
`avant-soustraction-disklabel-bsd` et le `GENERIC` packagé permettent le retour
arrière.

### Passe 47 — chargeur de firmware noyau `firmware(9)` orphelin (`device firmware`)

Passe 47 : retrait de **`device firmware`** (héritée de `std.dev:63`,
`# firmware assist module`), qui compile **`kern/subr_firmware.c`**
(`optional firmware`, `conf/files:3942`). Ce fichier fournit l'API `firmware(9)` —
`firmware_register` / `firmware_get` / `firmware_get_flags` / `firmware_put` /
`firmware_unregister` — un chargeur qui copie dans le noyau une image binaire
enregistrée par un module (`firmware_register`) ou préchargée par le loader
(`FIRMWARE_PRELOAD`).

**Aucun fichier compilé** n'appelle ces symboles sur la cible. Les appelants recensés
dans `sys/` appartiennent tous à des pilotes **déjà retirés** des passes précédentes :
NIC filaires/wifi (`ath`, `bwi`/`bwn`, `cxgb`/`cxgbe`, `ice`, `ipw`,
`iwi`/`iwm`/`iwn`/`iwx`, `malo`, `mlx5`, `mwl`, `mxge`, `oce`, `ral`/`rtwn`, `wpi`,
`otus`, `usb/wlan/*`), HBA SCSI/FC (`isp`, `ispfw`, `ocs_fc`), accélérateurs (`qat`,
`qat_c2xxx`, `liquidio`) et pilotes de SoC (`tegra_xhci`, `bcm2835`, `imx6_sdma`). Le
seul consommateur générique, `compat/linuxkpi/common/src/linux_firmware.c`, appartenait à
`COMPAT_LINUXKPI` (retiré passe 40). Le `config -x` du noyau MIRAI ne contient plus aucun
`device` porteur (`isp=0`, `iwm=0`, `mlx5=0`, `qat=0`…).

Effet mesuré : **−6 200 o (−0,069 %)** (`text` −7 131 o). Boot propre (`uname -i` →
`MIRAI`, 0 erreur au `dmesg`, `vtnet0`/`lo0`, `vtnet0` conserve son adresse IPv4,
11 points de montage ZFS, `firmware` absent de `config -x`, symboles `firmware_*` hors du
noyau lié, 38 → 37 `device`). NE SONT PAS touchés : le chargement d'images par le loader
(`kern/link_elf.c`, `MODULE_PNP_INFO`), les pilotes présents (dont le bloc virtio
`vtrnd0`/`vtblk0`/`vtnet0` et `armv8crypto`), ZFS, la pile bloc, ni le mécanisme de
récupération. Le boot environment `avant-soustraction-firmware` et le `GENERIC` packagé
permettent le retour arrière.

### Passe 48 — schéma de partitionnement MBR (DOS) orphelin (`GEOM_PART_MBR`)

Passe 48 : retrait de **`options GEOM_PART_MBR`** (héritée de `arm64/conf/DEFAULTS:12`,
déclaration `conf/options:133` → `opt_geom.h`), qui compile le **schéma de
partitionnement MBR** (`geom/part/g_part_mbr.c`, `optional geom_part_mbr`,
`conf/files:3744`) — la table de partitions héritée des PC (DOS/Windows).

La passe 46 l'avait **conservée** pour la lecture de supports amovibles au format DOS.
Depuis, les passes de retrait du stockage amovible (`cd` optique, `umass` USB) et du
stockage NVMe ont réduit la cible à son **unique** disque virtio-blk `vtblk0`,
partitionné en **GPT** (`gpart show` : `efi`, `freebsd-swap`, `freebsd-zfs`). Aucun
support au format DOS ne peut plus être présenté : `GEOM_PART_MBR` est désormais
**orphelin**.

Vérifié (`releng/15.1`) : le seul fichier qui mentionne le symbole `GEOM_PART_MBR` est
`g_part_mbr.c` lui-même ; le schéma **s'auto-enregistre**
(`G_PART_SCHEME_DECLARE(g_part_mbr)` → `g_part_register`), il n'existe donc **aucun appel
direct** à ses symboles. Les occurrences de `G_PART_ALIAS_MBR` (`g_part.h:79` valeur
d'énumération, `g_part.c:109` table d'alias, `g_part_gpt.c:277` table interne de GPT) sont
**indépendantes** du schéma compilé. `GEOM_PART_EBR` (chaînes étendues) n'est ni dans
`DEFAULTS` ni dans la configuration : `g_part_ebr.c` n'est pas compilé.

Effet mesuré : **−2 040 o (−0,023 %)** (`text` −2 798 o). Boot propre (`uname -i` →
`MIRAI`, 0 erreur au `dmesg`, `vtnet0`/`lo0`, `vtnet0` conserve son adresse IPv4,
11 points de montage ZFS, `GEOM_PART_MBR` absent de `config -x`, symboles `g_part_mbr`
hors du noyau lié, 56 → 55 `options`, `gpart show` toujours fonctionnel — schéma `GPT`).
NE SONT PAS touchés : `GEOM_PART_GPT` (le découpage réel de la cible), `GEOM_LABEL` (alias
`/dev/gpt/*`), ZFS, la pile bloc (`GEOM`) de base, la récupération via `md`/`loop`, ni le
chargeur. Le boot environment `avant-soustraction-mbr` et le `GENERIC` packagé permettent
le retour arrière.

### Passe 49 — cadre de pseudo-systèmes de fichiers orphelin (`PSEUDOFS`)

Passe 49 : retrait de **`options PSEUDOFS`** (héritée de `std.arm64:39`,
`# Pseudo-filesystem framework`, déclaration `conf/options:273` → `opt_dontuse.h`), qui
compile `fs/pseudofs/*.c` (`optional pseudofs`, `conf/files:3664-3667`) — le **cadre de
pseudo-systèmes de fichiers** (`pfs_mount`, `pfs_vncache`, `pfs_vnops`), brique commune aux
pseudo-fs en lecture seule qui projettent un arbre de fichiers virtuel.

La passe 26 avait retiré `PROCFS` en **conservant** `PSEUDOFS`, en le justifiant comme
« socle du montage pseudo-fs, requis par `devfs`/`fdescfs` ». Ce point était **inexact** :
après vérification, ni `devfs` ni `fdescfs` ne dépendent de `pseudofs` (`grep` sur
`fs/devfs/` et `fs/fdescfs/` : aucune occurrence de `pseudofs`/`pfs_`). Les seuls fichiers
qui incluent `fs/pseudofs/pseudofs.h` ou référencent des symboles `pfs_*` sont
`fs/procfs/*.c` (`optional procfs`, **retiré** passe 26) et `compat/linprocfs`,
`compat/linsysfs`, `compat/lindebugfs` (`optional linprocfs`/`linsysfs`/`lindebugfs`,
**non compilés** : `COMPAT_LINUXKPI` retiré passe 40). Le noyau lié ne contenait donc plus
aucun **consommateur compilé** : le cadre était **orphelin**.

Effet mesuré : **−8 192 o (−0,091 %)** (`text` −20 209 o). Boot propre (`uname -i` →
`MIRAI`, 0 erreur au `dmesg`, `vtnet0`/`lo0`, `vtnet0` conserve son adresse IPv4,
11 points de montage ZFS + `devfs`, 54 `options`, `pseudofsmodule` hors du noyau lié,
`ps`/`zpool status`/`ls /dev` nominaux). NE SONT PAS touchés : ZFS, `devfs` (racine `/dev`),
`MSDOSFS` (`/boot/efi`), `tmpfs`, la pile `VFS` de base, ni le mécanisme de récupération. Le
boot environment `avant-soustraction-pseudofs` et le `GENERIC` packagé permettent le retour
arrière.

### Passe 50 — pile IPv6 retirée, cible IPv4 seule (`INET6`)

Passe 50 : retrait de **`options INET6`** (héritée de `std.arm64:13`,
`# IPv6 communications protocols`, déclaration `conf/options:444` → `opt_inet6.h`), qui
compile la **pile IPv6** : les 29 fichiers `optional inet6` de `conf/files`
(`netinet6/*.c` — `ip6_input`/`ip6_output`/`nd6*`/`icmp6`/`in6*`/`mld6`/`raw_ip6`…), plus
les sections `#ifdef INET6` du cœur `INET` partagé (`netinet/udp_usrreq.c`, `tcp_subr.c`,
`in_pcb.c`, `ip_input.c`…).

Contrairement aux passes précédentes, ce n'est **pas un orphelin** mais un **sous-système
fonctionnel** que la cible n'exploite pas. Vérifié avant retrait : le noyau MIRAI ne porte
**aucune adresse IPv6 hors boucle locale** — les seules sont `::1` et `fe80::1%lo0` sur
`lo0` ; `vtnet0` est **IPv4 seule** (`10.0.2.15/24`, passerelle NAT QEMU `10.0.2.2`), seule
pile dont dépendent SSH, NTP et la résolution. Aucune option compilée ne tire IPv6
(`IPSEC`/`SCTP`/`CARP`/`TCP_OFFLOAD`/`FLOWTABLE`/`RSS` sont absents de `config -x`).

Effet mesuré : **−381 528 o (−4,245 %)** (`text` −317 305 o). Boot propre (`uname -i` →
`MIRAI`, 0 erreur au `dmesg`, `vtnet0`/`lo0`, `vtnet0` conserve son adresse IPv4,
11 points de montage ZFS + `devfs`, 53 `options`, 0 symbole `ip6_`/`in6_`/`nd6_`, plus
aucune adresse IPv6). NE SONT PAS touchés : la pile **IPv4** (`INET`), `vtnet0` et le bloc
virtio-net, le routage IPv4, ZFS, `sshd`/`ntpd` (écoute IPv4) ni le mécanisme de
récupération. Le boot environment `avant-soustraction-inet6` et le `GENERIC` packagé
permettent le retour arrière.

### Passe 51 — système de fichiers en mémoire non utilisé (`TMPFS`)

Passe 51 : retrait de **`options TMPFS`** (héritée de `std.arm64:40`,
`# Efficient memory filesystem`, déclaration `conf/options:276` → `opt_dontuse.h`), qui
compile `fs/tmpfs/*.c` (`optional tmpfs`, `conf/files:3685-3688`) — le **système de
fichiers en mémoire** (`tmpfs`), montable via `mount -t tmpfs`.

Vérifié avant retrait : **aucun `tmpfs` n'est monté** (`mount -t tmpfs` : vide) et
`/etc/fstab` ne le mentionne pas (racine ZFS, `/boot/efi` msdosfs, swap). Les seules
mentions de `tmpfs` hors de `fs/tmpfs/` sont des **commentaires** (`kern/vfs_vnops.c`,
`kern/uipc_shm.c`, `kern/kern_shutdown.c`, `kern/vfs_subr.c`, `kern/vfs_cache.c`,
`vm/vm_object.c`, `vm/vm_mmap.c`, `vm/vm_meter.c`) ; aucun fichier compilé n'inclut
`fs/tmpfs/tmpfs.h` ni n'appelle un symbole `tmpfs` (l'unique déclaration externe,
`swaptmpfspagerops` dans `vm/vm_pager.h`, n'est ni définie ni référencée). Le cadre était
**orphelin**.

Effet mesuré : **−83 104 o (−0,966 %)** (`text` −44 889 o). Boot propre (`uname -i` →
`MIRAI`, 0 erreur au `dmesg`, `vtnet0`/`lo0`, 11 points de montage ZFS + `devfs`, 52
`options`, 0 symbole `tmpfs`). NE SONT PAS touchés : ZFS (racine), `devfs` (racine `/dev`),
`MSDOSFS` (`/boot/efi`), `md`/`mdctl` (mécanisme de récupération), ni le VFS de base. Le
boot environment `avant-soustraction-tmpfs` et le `GENERIC` packagé permettent le retour
arrière.

### Passe 52 — système de fichiers UFS/FFS non monté (`FFS`, `SOFTUPDATES`)

Passe 52 : retrait de **`options FFS`** (héritée de `std.arm64:25`, `# Berkeley Fast
Filesystem`, déclaration `conf/options:268` → `opt_dontuse.h`) et de **`options
SOFTUPDATES`** (`std.arm64:26`, `conf/options:309` → `opt_ffs.h`), qui compilent la
**famille UFS/FFS** : `ufs/ffs/*.c` et `ufs/ufs/*.c` (tous `optional ffs`,
`conf/files:5297-5317`) — le système de fichiers historique de FreeBSD et ses mises à
jour logicielles (`softdep`).

Vérifié avant retrait : **aucun UFS/FFS n'est monté** (`mount | grep -ci ufs` = 0) ; la
racine est **ZFS**, `/boot/efi` est `MSDOSFS` et la swap est un `device` brut —
`/etc/fstab` ne mentionne aucun volume UFS. Les seules mentions de `ffs_`/`ufs_` hors de
la famille (`kern/vfs_bio.c`, `kern/vfs_subr.c`, `kern/vfs_cache.c`,
`kern/subr_witness.c`, `kern/uipc_mqueue.c`…) sont des **commentaires** ;
`kern/vfs_mountroot.c` ne référence pas `FFS`. Restent compilés via `GEOM_LABEL`
(`optional ffs | geom_label`) : `ffs_subr.c` et `ffs_tables.c` (lecture d'étiquettes), qui
n'incluent pas `opt_ffs.h` — d'où 23 symboles `ffs_`/`ufs_` résiduels dans le noyau lié.

Effet mesuré : **−371 936 o (−4,363 %)** (`text` −316 402 o). Boot propre (`uname -i` →
`MIRAI`, 0 erreur au `dmesg`, `zpool` `ONLINE`, 11 points de montage ZFS + `devfs`,
`/boot/efi` monté, 50 `options`). NE SONT PAS touchés : ZFS (racine), `MSDOSFS`
(`/boot/efi`), `GEOM_LABEL`, `devfs`, ni le mécanisme de récupération (boot environment +
`GENERIC` packagé). Le boot environment `avant-soustraction-ffs` et le `GENERIC` packagé
permettent le retour arrière.

### Passe 53 — framework Flattened Device Tree inutilisé (`FDT`)

Passe 53 : retrait de **`options FDT`**, déclarée par chaque configuration de plateforme
arm64 (héritée via `include GENERIC` → `sys/arm64/conf/std.*` : `std.virt:27`,
`std.arm:22`, `std.broadcom:33`, `std.cavium:26`, `std.marvell:54`…, soit une quinzaine
de déclarations redondantes). L'option compile le **framework Flattened Device Tree** —
le mécanisme d'énumération de bus : `dev/fdt/*` (`fdt_common.c`, `simplebus.c`,
`fdt_clock.c`… ; `optional fdt`, `conf/files:1701-1709`), `dev/ofw/*` (`ofw_bus_subr.c`,
`ofw_fdt.c`, `openfirm.c`… ; `optional fdt`, `conf/files:2621-2631`) et
`contrib/libfdt/*` (`conf/files:620-625`).

Ce n'est pas un sous-système fonctionnel exploité ailleurs (comme `INET6`/`TMPFS`), mais
le **mécanisme d'énumération de bus** dont la cible n'a pas besoin : la VM démarre via
**UEFI/ACPI** — `dmesg` montre `acpi0`, et tous les bus réels s'attachent par ACPI
(`acpi0` → `psci0`/`gic0` ; PCI via `pci_host_generic_acpi.c` ; console PL011 `uart0` ;
`virtio_blk`/`vtnet`/`virtio_gpu`). Aucun arbre FDT n'est passé au noyau
(`arm64_bus_method = ARM64_BUS_ACPI`).

Le retrait s'appuie sur un **précédent amont** : FreeBSD fournit
`sys/arm64/conf/LINT-ACPI` (`include ../../conf/NOTES` ; `nooptions FDT`) — une
configuration arm64 **ACPI seule sans FDT** est donc un usage supporté par l'amont, sans
patch (principe 2).

Effet mesuré : **−235 544 o (−2,889 %)**, symboles `fdt`/`ofw`/`OF_` liés **592 → 56**,
`FDT` absent de `opt_global.h` et de la config effective. Boot propre (`uname -i` →
`MIRAI`, 0 erreur au `dmesg`, `acpi0` + GICv3 attachés, `zpool` `ONLINE`, 11 points de
montage ZFS + `devfs`, `/boot/efi` monté, `vtnet0` IPv4 `10.0.2.15` intacte, 37
`device`). NE SONT PAS touchés : `acpi`, `pci`, GICv3, `uart`/`pl011`, `virtio*`/`vtnet`,
ZFS, la pile réseau ni le mécanisme de récupération. Le boot environment
`avant-soustraction-fdt` et le `GENERIC` packagé permettent le retour arrière.

### Passe 54 — frameworks de plateforme embarquée devenus orphelins (`clk`, `phy`, `regulator`)

Passe 54 : retrait de **`nodevice clk`**, **`nodevice phy`** et **`nodevice regulator`**,
déclarés par `sys/arm64/conf/std.dev:64/65/68` (hérités via `include GENERIC`). Ce sont
les frameworks de plateforme embarquée — horloges (`dev/clk`), PHY (`dev/phy`) et
régulateurs de tension (`dev/regulator`) — utilisés par les pilotes **FDT** d'énumération
par arbre de périphériques.

Ces trois `device` avaient été **écartés à la passe 30** : leur retrait cassait alors le
lien du noyau, car des pilotes **compilés** les référençaient (principalement
`generic_xhci_fdt.c` pour `phy_get`/`phynode_*`, et des pilotes FDT pour `clk_*`/
`regulator_*`). La **passe 53** (retrait de `options FDT`) a supprimé **tous** ces
consommateurs FDT : ils sont donc devenus des **orphelins propres**.

Vérification avant retrait : plus aucun fichier effectivement compilé ne référence
`clk_*`/`clknode_*`, `phy_get`/`phynode_*` ni `regulator_*`/`regnode_*` — en particulier
aucun consommateur ACPI (`dev/acpica`, `dev/acpi_support`, `pci_host_generic_acpi.c`,
`generic_xhci.c`, `virtio/*`). **`gpio` N'EST PAS retiré** : la cible ACPI l'utilise via
`dev/gpio/acpi_gpiobus.c` et `dev/gpio/gpioaei.c` (`optional acpi gpio`, cf. « Éléments
examinés mais non retenus »).

Effet mesuré : **−91 696 o (−1,158 %)**, `clk`/`phy`/`regulator` absents de la config
effective et **0 symbole résiduel** (`clk_get`/`clknode_`/`phynode_`/`regnode_`), nombre
de `device` **37 → 34**. Boot propre (`uname -i` → `MIRAI`, 0 erreur au `dmesg`, `acpi0`
+ GICv3 attachés, `zpool` `ONLINE`, 11 points de montage ZFS + `devfs`, `/boot/efi`
monté, `vtnet0` IPv4 `10.0.2.15` intacte, 33 `options`). NE SONT PAS touchés : `acpi`,
`pci`, GICv3, `uart`/`pl011`, `virtio*`/`vtnet`, `gpio`, ZFS, la pile réseau ni le
mécanisme de récupération. Le boot environment `avant-soustraction-clk-phy-regulator` et
le `GENERIC` packagé permettent le retour arrière.

### Passe 55 — périphériques de plateforme virt déclarés mais non exercés (`acpi_ged`, `armv8crypto`)

Passe 55 : retrait de **`nodevice acpi_ged`** et **`nodevice armv8crypto`**, deux pilotes
feuilles hérités des configurations de plateforme arm64 :

- **`acpi_ged`** (`sys/arm64/conf/std.virt` ; `optional acpi_ged acpi`, `conf/files:766`)
  — le *Generic Event Device* ACPI : il n'installe qu'un gestionnaire d'événements
  (`_EVT`) pour la plateforme. La cible n'émet aucun événement GED ; le redémarrage passe
  par **PSCI** (`psci0`), pas par GED.
- **`armv8crypto`** (`sys/arm64/conf/std.dev` ; `optional armv8crypto`,
  `conf/files.arm64:164-177`) — l'accélérateur cryptographique matériel ARMv8
  (AES-CBC/XTS/GCM). Aucun consommateur du cadre `crypto` n'est actif sur la cible (ZFS
  non chiffré, pas d'IPsec, pas de GELI).

Vérification avant retrait : les symboles de ces deux pilotes (`acpi_ged_*`,
`armv8_crypto_*`, `armv8_aes_*`) ne sont référencés par **aucun autre** fichier compilé
(`grep -rln`) ; en particulier, le symbole `armv8_crc32c`, qui pourrait sembler lié à
`armv8crypto`, provient en réalité de `libkern/arm64/crc32c_armv8.S` (`standard`) et est
donc **indépendant** du `device armv8crypto`. Le cadre **`crypto` est conservé** (requis
par ZFS, cf. « Éléments examinés mais non retenus ») : seul l'accélérateur matériel est
retiré, le logiciel `cryptosoft` reste.

Effet mesuré : **−8 184 o (−0,105 %)**, `acpi_ged` et `armv8crypto` absents de la config
effective et **0 symbole résiduel**, nombre de `device` **34 → 32**. Boot propre
(`uname -i` → `MIRAI`, 0 erreur au `dmesg`, `acpi0` + GICv3 attachés, `zpool` `ONLINE`,
11 points de montage ZFS + `devfs`, `/boot/efi` monté, `vtnet0` IPv4 `10.0.2.15` intacte,
33 `options`). NE SONT PAS touchés : `acpi`, `pci`, GICv3, `gpio`, `pl011`/`uart`, `vt`,
`virtio*`/`vtnet`, `bpf` (requis DHCP), ZFS, la pile réseau ni le mécanisme de
récupération. Le boot environment `avant-soustraction-plateforme-virt` et le `GENERIC`
packagé permettent le retour arrière.

### Passe 56 — pilote SMBIOS non consommé par la cible (`smbios`)

Passe 56 : retrait de **`nodevice smbios`**, déclaré `standard` par
`sys/arm64/conf/std.arm64:108` et compilé depuis `dev/smbios/smbios.c`. Ce pilote lit les
tables SMBIOS/DMI fournies par le firmware et les publie (`kenv smbios.*`,
`dev.smbios.*`).

C'est un **orphelin** : aucun fichier **compilé** de la cible ne consomme ses symboles.
Ses seuls appelants en amont sont `dev/ipmi/*` (`ipmi_smbios.c`, `ipmi_pci.c`…) — IPMI
n'est pas dans `MIRAI` — et `contrib/dev/athk/*` (pilotes sans-fil ath10k/ath11k), eux
aussi retirés (famille sans-fil), donc absents. Ni le boot, ni ZFS, ni le réseau
n'utilisent SMBIOS.

Effet mesuré : **−1 280 o (−0,016 %)**, `smbios` absent de la config effective et de
`dmesg`, nombre de `device` **32 → 31**. Boot propre (`uname -i` → `MIRAI`, 0 erreur au
`dmesg`, `acpi0` + GICv3 attachés, `zpool` `ONLINE`, 11 points de montage ZFS + `devfs`,
`/boot/efi` monté, `vtnet0` IPv4 `10.0.2.15` intacte, 33 `options`, `efirtc0` — source
d'heure — toujours attaché). NE SONT PAS touchés : `acpi`, `pci`, GICv3, `gpio`,
`pl011`/`uart`, `vt`, `virtio*`/`vtnet`, `efirtc`, ZFS, la pile réseau ni le mécanisme de
récupération. Le boot environment `avant-soustraction-smbios` et le `GENERIC` packagé
permettent le retour arrière.

### Éléments examinés mais non retenus

Certaines familles repérées comme candidates ont été **écartées** après vérification des
dépendances (retrait non propre ou fonctionnalité requise par la cible). Les retirer
casserait soit le lien, soit une fonction nécessaire — elles **restent** donc dans
`MIRAI` :

- **`crypto` (OpenCrypto)** — requis par **ZFS** (`crypto_os.c`) : le framework de
  chiffrement ne peut pas être retiré tant que ZFS est en racine (cf. passe 22, qui
  retire seulement `KERN_TLS`).
- **`coresight`** — déclaré `standard` dans `files.arm64` (support de débogage matériel
  ARM) : non retirable par KCONF.
- **`HWPMC_HOOKS`** (profilage matériel) — examiné en 2026-12-11 comme famille
  soustractive : le retrait casse la compilation de `sys/arm/arm/pmu.c` (compilé
  `standard` pour arm64), qui réutilise sa variable locale `r` **uniquement** sous
  `#ifdef HWPMC_HOOKS` (`-Werror` → *variable set but not used*). Un retrait propre
  exigerait **un patch de la source amont**, ce que le projet évite (principe 2) ; la
  famille est donc conservée.
- **`NETLINK`** (famille de sockets `AF_NETLINK`) — examiné en 2026-12-11 : le retrait
  casse la compilation de `netlink_glue.c` (compilé `standard` dans `files`), dont le
  chemin de repli `#ifndef NETLINK` référence `get_stub_writer`, **non déclaré** hors
  `NETLINK` dans cette révision (`-Werror` → *implicit function declaration*). Là encore,
  un retrait propre exigerait un patch amont : la famille reste.
- **`KTRACE`** (traçage d'appels-système `ktrace(2)`/`utrace(2)`) — examiné en
  2026-12-12 : les sites d'appel compilés des `ktr*` sont bien sous `#ifdef KTRACE` et
  `kern/kern_ktrace.c` est gardé proprement (le retrait réduit les syscalls 63/64 à
  `ENOSYS`), mais le retrait casse la compilation de `kern/subr_syscall.c` : son appel
  **inconditionnel** `exterr_copyout(td)` (l. 213) n'obtient la déclaration `<sys/uio.h>`
  (l. 87) que **transitivement** via `#include <sys/ktrace.h>`, lui-même placé dans un
  `#ifdef KTRACE`. Hors `KTRACE`, `subr_syscall.c` ne voit plus `exterr_copyout`
  (`-Werror` → *implicit function declaration*). Un retrait propre exigerait de sortir
  `#include <sys/uio.h>` de son `#ifdef` — **patch de la source amont** que le projet
  évite (principe 2) ; l'option reste donc dans `MIRAI`.
- **`gpio`** (framework GPIO, `dev/gpio`) — examiné en 2026-12-11 (cf. passe 30) puis
  ré-examiné en 2026-12-12 : contrairement à `clk`/`phy`/`regulator` (retirés en
  **passe 54** une fois la passe 53 — `FDT` — passée, cf. supra), `gpio` **reste** dans
  `MIRAI` : la cible ACPI l'utilise réellement via `dev/gpio/acpi_gpiobus.c` et
  `dev/gpio/gpioaei.c` (`optional acpi gpio`), compilés avec `acpi`. Le retrait casserait
  le lien. (`clk`/`phy`/`regulator` étaient écartés en passe 30 parce que `fdt` étant
  `standard` alors, des pilotes FDT compilés — `generic_xhci_fdt.c` pour `phy_get`/
  `phynode_*`, pilotes FDT pour `clk_*`/`regulator_*` — cassaient le lien ; la passe 53
  ayant supprimé tous ces consommateurs, leur retrait est devenu propre.)
- **`cpufreq`** (cadre de fréquence CPU) — examiné en 2026-12-12 (passe 45) : la cible
  ACPI/PCI n'attache aucun gouverneur (`cpufreq_dt` est pourtant compilé, `MK_FDT.arm64
  = yes`, mais reste inerte sans arbre FDT), mais le retrait casse le lien : trois
  fichiers compilés via `optional acpi` l'appellent — `acpi_perf.c`, `acpi_thermal.c`
  et `acpi_throttle.c` (l'interface `kern/cpufreq_if.m` est de plus `standard`). Retrait
  non propre sans patch amont : l'option reste.
- **`uart_ns8250`** (console série 8250/16550) — examiné en 2026-12-12 (passe 45), puis
  ré-examiné en passe 55 : la cible démarre en ACPI et utilise la console PL011
  (`uart0`), mais le retrait casse le **lien**. Le motif invoqué en passe 45
  (`uart_cpu_fdt.c`, compilé parce que `fdt` était alors `standard`) **n'est plus exact**
  depuis la passe 53 (retrait de `FDT`) : le fichier n'est plus compilé. Le blocage
  subsiste toutefois via deux fichiers **toujours compilés** qui référencent
  `uart_ns8250_class` (`dev/uart/uart_dev_ns8250.c`, `optional uart uart_ns8250`) :
  `sys/dev/uart/uart_cpu_arm64.c:121` (`optional uart`, inconditionnel) et
  `sys/dev/uart/uart_bus_pci.c:295/303` (`optional uart pci`, tous deux présents). Retrait
  non propre sans patch amont : le pilote reste.
- **`efidev`** (périphérique EFi, `/dev/efi`) — examiné en 2026-12-12 (passe 45) : requis
  par `dev/efidev/efirt.c` (`efirt`), lui-même nécessaire au sous-système EFI RT
  (`EFIRT`) conservé pour le boot UEFI. Le nœud `/dev/efi` est de plus présent. Retrait
  non propre : le pilote reste.
- **`loop`** (interface boucle `lo0`, `net/if_loop.c`) et **`md`** (disque mémoire,
  `dev/md/md.c`, `/dev/mdctl`) — examinés en 2026-12-12 (passe 45) : `loop` est
  **essentiel** (l'interface `lo0` est montée à chaque boot, cf. `ifconfig -l`), et `md`
  participe au **mécanisme de récupération** (le chargeur `vfs_mountroot.c` gère la
  substitution `md#`) — intouchable au titre du principe 5. Ils restent.
- **`uinput`** (`dev/evdev/uinput.c`, `/dev/uinput`) — examiné en 2026-12-12 (passe 45) :
  feuille propre (aucun consommateur compilé), mais requise par l'environnement
  **Wayland** (injection d'événements d'entrée) et déclarée par `std.dev:74`. Conservé.
- **`bpf`** (Berkeley Packet Filter) — examiné en 2026-12-12 (passe 55) : déclaré par
  `sys/arm64/conf/std.dev` (`device bpf`), dont le commentaire amont rappelle qu'il est
  **requis par le client DHCP**. La cible obtient son adresse par DHCP sur `vtnet0`
  (`10.0.2.15`), le retrait casserait donc la configuration réseau au démarrage : il
  reste.
- **`efirtc`** (horloge temps réel EFI, `dev/efidev/efirtc.c`) — examiné en 2026-12-12
  (passe 56) : feuille **au niveau du lien** (aucun autre fichier compilé ne le
  référence), mais il s'enregistre comme **source d'heure** (`efirtc0: registered as a
  time-of-day clock`). Sans lui, le noyau n'aurait plus d'horloge murale au démarrage
  (heure fausse jusqu'à synchronisation NTP), ce qui affecterait journaux et certificats.
  Conservé (principe 5 : ne pas casser un mécanisme nécessaire).
- **`CC_CUBIC`** (algorithme de contrôle de congestion TCP CUBIC, `std.arm64:14`) —
  examiné en 2026-12-12 (passe 56) : feuille au niveau du lien, mais son retrait
  **changerait le comportement par défaut** de la pile réseau (repli sur newreno, la cible
  étant joignable en TCP) : ce n'est pas un élément *inutilisé*, mais un algorithme en
  service. Conservé.
- **`NVME_USE_NVD`** et **`SCSI_DELAY`** (options vestigiales) — examinées en 2026-12-12
  (passe 45) : leurs seuls consommateurs compilés ont déjà été retirés —
  `dev/nvme/nvme_sysctl.c` (NVMe retiré en passe 8 ; `NVME_USE_NVD` → `opt_nvme.h`) et
  `cam/scsi/scsi_all.c` (CAM/SCSI retiré en passe 13 ; `SCSI_DELAY` → `opt_scsi.h`). Un
  `nooptions` serait donc **sans effet binaire mesurable** (les en-têtes générés
  `opt_nvme.h`/`opt_scsi.h` ne sont plus inclus par aucun fichier compilé) : le gain
  serait nul, ces options sont laissées telles quelles.
- **`GZIO`** (backend gzip du compresseur interne) — examiné en 2026-12-12 (passe 46) :
  `kern/subr_compressor.c` (fichier `standard`) ne compile le codec `gzip_methods` que
  sous `#ifdef GZIO`, et ses seuls consommateurs compilés (`kern_shutdown.c`,
  `kern_ucoredump.c`) s'en servent pour les **dumps** — le noyau est configuré pour
  compresser ses vidages en gzip (`kern.kerneldump_gzlevel = 6`, `kern_shutdown.c` →
  `compressor_init(…, COMPRESS_GZIP, …)`). Retirer `GZIO` priverait les dumps de leur
  format par défaut, ce que le principe 5 (mécanisme de récupération intouchable)
  proscrit : l'option reste. `ZSTDIO` est quant à lui requis par **OpenZFS**
  (`zfs_zstd.c`) et reste également.
