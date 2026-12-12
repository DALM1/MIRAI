# MIRAI — Modules loadables (Phase 1)

Étude demandée par la Phase 1 : recenser ce qui est construit **statiquement** dans le
noyau `MIRAI`, ce qui pourrait être chargé à la demande (`kldload` / `kldstat`), et
**mesurer l'effet** sur la taille du noyau et sur l'empreinte de démarrage
(« mini-root »). Étude **non destructive** : aucune modification de configuration ni de
noyau ; seuls des relevés ont été faits, sur un boot réel en VM.

## 1. Principe directeur

`documentation/architecture/ARCHITECTURE.md` (§3) fixe la règle :

> Les modules loadables (`kernel/modules/`) sont préférés aux options statiques quand la
> fonctionnalité n'est pas nécessaire au boot.

L'étude évalue donc, pour chaque élément statique, s'il est **nécessaire au boot** — auquel
cas il reste statique — ou s'il peut être reporté en module.

## 2. Méthode de relevé (reproductible)

Sur la VM démarrée sous `MIRAI` (aarch64, QEMU/HVF) :

```sh
dev=infrastructure/virtualization/qemu/mirai-dev.sh
"$dev" run 'uname -i && sysctl -n kern.bootfile'   # identité du noyau
"$dev" run 'kldstat'                                # modules réellement chargés
"$dev" run 'sysctl -n kern.conftxt'                 # config effective (device/options)
"$dev" run 'ls -1 /boot/kernel.MIRAI/*.ko | wc -l'  # modules embarqués
"$dev" run 'sysctl -n kern.module_path'             # chemins de chargement
```

## 3. Relevé mesuré

Relevé du 2026-12-12, boot réel sous `MIRAI`, `kern.bootfile=/boot/kernel.MIRAI/kernel` :

| Grandeur | Valeur mesurée |
| --- | --- |
| Noyau statique `MIRAI` | **7 815 232 o** (31 `device`, 33 `options` effectives) |
| Modules `.ko` embarqués (`/boot/kernel.MIRAI/`) | **663 fichiers**, 39 283 712 o (≈ 39 Mo, taille logique) |
| Répertoire `/boot/kernel.MIRAI/` | 42 Mo alloués (ZFS compressé ; contient aussi `kernel`, `linker.hints`) |
| Modules **chargés au boot** (hors noyau) | **6** : `zfs.ko`, `acl_nfs4.ko`, `xdr.ko`, `hms.ko`, `hidmap.ko`, `virtio_random.ko` (≈ 3,9 Mo) |
| Repli packagé `/boot/kernel/` (GENERIC) | 722 `.ko`, 44 021 760 o (≈ 44 Mo) |
| `kern.module_path` | `/boot/kernel.MIRAI;/boot/modules;/boot/firmware;/boot/dtb;/boot/dtb/overlays` |

Point clé : **le noyau ne contient pas ZFS en statique**. `zfs.ko` (3,83 Mo) est chargé par
`/boot/loader.conf` (`zfs_load="YES"`) **avant le montage de la racine ZFS**. Le mécanisme
de modules loadables est donc **déjà exercé sur le chemin de boot critique** — ce qui
démontre qu'un module peut être chargé avant la racine, mais aussi que toute bascule d'un
`device` de boot en module impose une entrée `loader.conf`.

## 4. Axe A — convertir statique → loadable

Croisement des 31 `device` statiques avec les `.ko` présents :

- **18 ont un module homonyme** (16 exacts, plus `vtnet`→`if_vtnet.ko` et `md`→`geom_md.ko`),
  d'un total d'environ **1 506 408 o (≈ 1,47 Mo)** :
  `mem uart kbdmux crypto evdev uinput xhci usb usbhid hkbd ukbd hid hidbus virtio
  virtio_pci virtio_blk vtnet md`.
- **13 n'ont pas de module homonyme** (resteront statiques quoi qu'il arrive) :
  `efidev efirtc pci cpufreq gpio loop ether bpf uart_ns8250 acpi pl011 vt virtio_gpu`.

Répartition selon la chaîne de démarrage :

| Catégorie | `device` | Raison |
| --- | --- | --- |
| **Chemin de boot — rester statique** | `acpi`, `mem`, `efidev`, `efirtc`, `pci`, `virtio`, `virtio_pci`, `virtio_blk`, `crypto`, `uart`/`uart_ns8250`/`pl011`, `kbdmux`, `vt` | énumération plateforme, disque racine (`vtbd0`), console, opencrypto (ZFS) |
| **Différable — candidat module** | `xhci`, `usb`, `usbhid`, `hkbd`, `ukbd`, `hid`, `hidbus`, `evdev`, `uinput`, `md`, `vtnet` | chaîne d'entrée USB, systèmes de fichiers/périphériques non requis avant le montage de la racine |

Effet « noyau » **estimé** : au plus ≈ 0,6–1,5 Mo déplaçables hors du noyau résident — en
pratique surtout la chaîne USB/entrée (≈ 600–700 Ko), les autres étant sur le chemin de
boot.

**Constat décisif.** Convertir un `device` statique en module **ne réduit pas l'empreinte
livrée** : le `.ko` reste construit et embarqué dans `/boot/kernel.MIRAI/`, et doit de
toute façon être chargé. Le gain se limite à la taille du binaire noyau **résident**, au
prix d'un risque accru sur le chemin de boot et d'une dépendance à `loader.conf`. L'effet
sur l'empreinte « mini-root » est donc **nul** — voire négatif (un fichier de plus).

## 5. Axe B — l'ensemble de modules livré (le vrai gisement)

L'ensemble livré **n'est pas** une copie intégrale du GENERIC : **59 modules** présents
dans le GENERIC packagé sont **absents** de `MIRAI`. Leur absence correspond
thématiquement aux familles retirées par les passes soustractives — `aw_*` et `rk*`
(SoC), `mac_*` (cadre MAC), `sctp`, `ipsec`, `ipfw_nat64`/`ipfw_nptv6`, `sdhci_fdt`
(FDT), `systrace_freebsd32` (`COMPAT_FREEBSD32`), `fib_dxr` (`FIB_ALGO`), `mlx4en`/`mlx5en`…
Le build `MIRAI` exerce donc un **filtrage partiel** des modules selon la config.

Mais **l'essentiel subsiste** : les `.ko` des pilotes explicitement rejetés restent
construits et embarqués, car leur `Makefile` ne dépend pas de la config du noyau.

| Famille retirée (passe) | `.ko` encore embarqué |
| --- | --- |
| Réseau filaire non-virtio (`em`, `axa`…) | `if_em.ko`, `if_axa.ko` |
| Stockage non utilisé (`ahci`, SD/MMC) | `ahci.ko`, `sdhci.ko` |
| Audio | `snd_hda.ko` |
| Systèmes de fichiers optique/réseau | `cd9660.ko`, `udf.ko`, `nfsd.ko` |
| Pare-feu, NVMe-oF, TCP alternatif | `pf.ko`, `nvmf.ko`, `tcp_bbr.ko`, `tcp_rack.ko` |
| Plateforme virt non exercée | `acpi_ged.ko`, `armv8crypto.ko` |

Sur les ≈ 39 Mo de modules, seuls ≈ 3,9 Mo sont chargés : **≈ 35 Mo de `.ko` ne sont jamais
chargés** par la cible. Le répertoire est dominé par des pilotes absents de la machine —
Wi-Fi (`if_rtw89.ko` 3,63 Mo, `if_rtw88.ko` 1,45 Mo, `if_iwlwifi.ko` 1,17 Mo), `ispfw.ko`
1,94 Mo, `cam.ko` 0,82 Mo, `pf.ko` 0,57 Mo…

C'est **ici** que se trouve l'effet réel sur l'empreinte « mini-root » : **≈ 35 Mo** — sans
toucher au noyau résident ni au chemin de boot.

## 6. Recommandation

1. **Ne pas convertir** les `device` statiques en modules dans l'immédiat : gain résident
   faible (≈ 0,6–1,5 Mo), contrepartie sur le chemin de boot — à rebours de la règle 5
   (`kernel/config/README.md` : « ne jamais casser le boot »).
2. **Cibler l'ensemble de modules livré** : définir une liste minimale (le jeu chargé au
   boot + ses dépendances) et ne livrer que celle-ci — par `MODULES_OVERRIDE` au
   `buildkernel`, ou par sélection à l'assemblage de l'image (Phase 7). Gain d'empreinte
   potentiel ≈ 35 Mo, sans risque sur la cible actuelle (devices fixes).
   *(Fait — voir §8.)*
3. **Conserver la voie module** pour toute fonctionnalité **future non nécessaire au
   boot** (cf. `kernel/modules/`), conformément à ARCHITECTURE §3.

## 7. Limites

- Le jeu chargé est relevé sur la cible QEMU actuelle (jeu de devices fixe) ; un ajout
  matériel (USB, carte réseau…) obligerait à enrichir la liste minimale.
- L'effet « noyau » de l'axe A est **estimé** par la taille des `.ko` homonymes ; une
  mesure exacte exigerait un build et un boot dédiés, volontairement non réalisés ici
  (étude non destructive).
- `/boot/kernel/` est le repli GENERIC packagé : sa taille n'est pas un coût propre à
  MIRAI.

## 8. Passe réalisée — réduction de l'ensemble de modules

Suite à la recommandation §6.2, une liste minimale a été appliquée au build **et**
validée par un boot réel.

- **Liste retenue** : `MODULES_OVERRIDE="zfs acl_nfs4 xdr hid virtio"` — exactement le
  jeu chargé au boot (ZFS + ACL NFSv4 + XDR + chaîne HID + transports virtio, `if_vtnet`
  compris), sous-arbres sélectionnés **récursivement**.
- **Mécanisme** : `sys/modules/Makefile` remplace la liste de premier niveau
  (`SUBDIR=${MODULES_OVERRIDE}`) ; `installkernel` (via `modules-install`) n'installe
  alors que ces sous-arbres.

| Grandeur | Avant | Après |
| --- | --- | --- |
| Modules `.ko` dans `/boot/kernel.MIRAI/` | 663 | **30** |
| Taille de `/boot/kernel.MIRAI/` | 42 Mo alloués | **7,1 Mo alloués** |
| Modules chargés au boot (`kldstat`) | 7 (dont noyau) | 7 (inchangé) |
| Noyau `kernel` | 7 815 232 o | 7 815 232 o (inchangé) |

Écart : **≈ −35 Mo** sur l'empreinte livrée, sans toucher au noyau résident ni au chemin
de boot.

**Validation** (boot réel, `mirai-dev.sh status`/`diag`) : ident `MIRAI`,
`bootfile=/boot/kernel.MIRAI/kernel`, racine ZFS montée, `vtnet0`/`lo0` opérationnels,
aucune erreur de chargement de module dans `dmesg`, mêmes 7 modules chargés qu'avant.
Mesures `avant-modules-minimaux` / `apres-modules-minimaux` : noyau 7 815 232 o,
7 modules. **Repli** : boot environment `avant-modules-minimaux` et jeu complet conservé
dans `/boot/kernel.MIRAI.old`.

```sh
MODULES_OVERRIDE="zfs acl_nfs4 xdr hid virtio"
sudo env MODULES_OVERRIDE="$MODULES_OVERRIDE" \
  make -C /usr/src -j"$(sysctl -n hw.ncpu)" buildkernel \
       TARGET=arm64 TARGET_ARCH=aarch64 KERNCONF=MIRAI
sudo env MODULES_OVERRIDE="$MODULES_OVERRIDE" \
  make -C /usr/src -j"$(sysctl -n hw.ncpu)" installkernel \
       TARGET=arm64 TARGET_ARCH=aarch64 KERNCONF=MIRAI INSTKERNNAME=kernel.MIRAI
```

La liste est celle de la **cible QEMU actuelle** (jeu de périphériques fixe) ; tout ajout
matériel impose de l'enrichir — ou de revenir à l'ensemble complet (`ALL_MODULES`).
