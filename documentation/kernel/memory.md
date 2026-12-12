# MIRAI — Gestion mémoire (Phase 1)

Étude demandée par la Phase 1 : recenser la gestion mémoire **effectivement compilée** dans
le noyau `MIRAI`, ses options associées et leur empreinte, afin de déterminer s'il existe un
levier **soustractif** justifiable pour la cible. Étude **non destructive** : seuls des
relevés ont été faits, sur un boot réel en VM.

## 1. Principe directeur

`documentation/architecture/ARCHITECTURE.md` (§3) fixe la règle : **soustractif avant
additif**. `kernel/config/README.md` (règle 5) protège la mémoire comme le reste du socle
critique :

> « Ne jamais casser le boot. ZFS, réseau, mécanisme de récupération et scheduler sont
> intouchables sans validation par un boot réel en VM. »

La gestion mémoire (`vm/vm_page`, `vm/vm_object`, pagination, `uma(9)`, swap) est un **cœur
non optionnel** de FreeBSD : on n'en retire pas un « pilote », on ne peut agir qu'au niveau
des **politiques** (tailles de zones, piles noyau, taille de page, swap) et de leurs
paramètres.

## 2. Méthode de relevé (reproductible)

Sur la VM démarrée sous `MIRAI` (aarch64, QEMU/HVF, 8 Gio, 6 vCPU) :

```sh
dev=infrastructure/virtualization/qemu/mirai-dev.sh
"$dev" run 'sysctl hw.physmem hw.realmem hw.pagesize vm.ndomains'
"$dev" run 'sysctl vm.kmem_size vm.kmem_size_scale vm.kmem_map_size'
"$dev" run 'sysctl -a vm | grep -E "v_(page|free|wire|inactive)_count"'
"$dev" run 'vmstat -m'                       # zones UMA (mémoire noyau allouée)
"$dev" run 'swapinfo -h'
"$dev" run 'sysctl -n kern.conftxt | grep -iE "vm_|kstack|maxdsiz|page_size|numa"'
```

## 3. Relevé mesuré

Relevé du 2026-12-12, boot réel sous `MIRAI`, `kern.bootfile=/boot/kernel.MIRAI/kernel` :

| Grandeur | Valeur mesurée |
| --- | --- |
| Mémoire physique | `hw.physmem` ≈ **8,57 Gio** / `hw.realmem` = 8 GiB |
| Taille de page | `hw.pagesize` = **4096 o** (4 KiB), `MAXPAGESIZES=4` |
| Nombre de domaines | `vm.ndomains` = **1** (mono-domaine ; `NUMA` retiré, passe 33) |
| Page count | `v_page_count` = 2 046 957 pages ; `v_free_count` ≈ 1 971 179 ; `v_wire_count` = 57 510 |
| Carte kmem | `vm.kmem_size` ≈ **7,81 Gio** (`scale=1`, défaut = mémoire physique) |
| kmem consommée | `vm.kmem_map_size` ≈ **165 Mio** |
| Pile noyau | `KSTACK_PAGES = 4`, `KSTACK_GUARD_PAGES = 1` (défauts `param.h`, non modifiés) |
| Swap | `/dev/vtbd0p2` = **2 Gio**, inutilisé (0 %) |

Mémoire noyau la plus consommée — zones `uma(9)` (`vmstat -m`) :

| Zone | Empreinte | Origine |
| --- | --- | --- |
| `solaris` | ≈ 15,7 Mo | caches ZFS (OpenZFS) |
| `bounce` | ≈ 16,9 Mo | tampons DMA *bounce* (busdma) |
| `devbuf` | ≈ 10,2 Mo | allocations de périphériques |
| `linker` / `intr` | ≈ 1,96 Mo chacun | modules, threads d'interruption |
| `sysctloid` | ≈ 1,58 Mo | arbre `sysctl` |
| `KTRACE` / `kdtrace` | ≈ 0,29 Mo | traçage (hérités de `GENERIC`) |

## 4. Options mémoire : **aucune explicitement fixée**

`kern.conftxt` (33 `options`) ne porte **aucune** option de gestion mémoire. Toutes celles
exposées par `sys/conf/options` sont donc laissées à leur **défaut** :

| Option (non définie) | Rôle | Défaut retenu |
| --- | --- | --- |
| `VM_KMEM_SIZE` / `_SCALE` / `_MAX` | bornage de la carte kmem | taille ≈ mémoire physique |
| `VM_BCACHE_SIZE_MAX` | plafond cache tampons (`buf`) | dérivé de la RAM |
| `VM_SWZONE_SIZE_MAX` | plafond zone de swap | dérivé de la RAM |
| `VM_NRESERVLEVEL` / `VM_LEVEL_0_ORDER` | réservation de superpages | défauts arm64 |
| `KSTACK_PAGES` / `KSTACK_MAX_PAGES` | taille de pile noyau | `KSTACK_PAGES=4` (`param.h`) |
| `MAXDSIZ` / `DFLDSIZ` | limites data/stack utilisateur | défauts `std` |
| `DEBUG_MEMGUARD` | garde mémoire (diagnostic) | **absent** (correct pour la production) |

Aucune option de **diagnostic** mémoire (`DEBUG_MEMGUARD`, `INVARIANTS`, `KSTACK_USAGE_PROF`)
n'est compilée dans `MIRAI`.

## 5. Éléments déjà retirés touchant la mémoire

Plusieurs passes soustractives ont déjà allégé des **consommateurs** de mémoire (sans
toucher au cœur `vm`) :

- **Passe 17** — `VIMAGE` : virtualisation de la pile réseau (supprime les structures par
  `vnet`). Cf. `kernel/config/README.md`.
- **Passe 23** — `RACCT`/`RCTL` : comptabilité de ressources (structures par `proc`/`ucred`).
- **Passe 25** — `MAC` : cadre d'étiquetage de sécurité.
- **Passe 33** — `NUMA` (`std.arm64:8`) : mono-domaine, `vm.ndomains=1`.
- **Passe 51** — `TMPFS` : système de fichiers en mémoire (jamais monté).
- **Passe 52** — `FFS`/`SOFTUPDATES` : cache tampons UFS (racine ZFS).

## 6. Leviers et empreinte

Contrairement aux modules (où un ensemble à retirer existait), la gestion mémoire
n'offre **aucun levier soustractif** : il n'y a ni `device` ni `options` de mémoire à
retirer dans la configuration actuelle. Les seuls leviers identifiés sont des **réglages**
(qui ne réduisent pas l'empreinte du binaire noyau, mais la mémoire résidente ou la
politique) :

- **`vm.kmem_size` ≈ mémoire physique** — par défaut, la carte kmem n'est pas bornée ; sur
  la VM de développement 8 Gio, c'est sans objet. Pour une cible embarquée contrainte
  (Phase 7, image), borner `VM_KMEM_SIZE` au build est le levier pertinent — c'est une
  **restriction**, pas un retrait, donc hors principe « soustractif ».
- **`KSTACK_PAGES` (4)** — réduire la pile noyau diminuerait la mémoire *wired* par thread
  (intérêt embarqué), au prix d'un risque de débordement de pile sous ZFS/DDB. Non retenu :
  gain non mesuré, risque élevé, aucun effet sur la taille du noyau.
- **Taille de page 4 KiB** — la cible utilise des pages de 4 KiB (`hw.pagesize=4096`). Un
  passage à 16 KiB réduirait le coût des tables de pages sur arm64, mais c'est un changement
  **global** (impacte tout le noyau et l'ABI utilisateur), donc hors d'une passe soustractive.
- **`VM_LEVEL_0_ORDER`/`VM_NRESERVLEVEL`** — superpages ; défauts adaptés, à ne pas figer
  sans mesure.

## 7. Recommandation

1. **Ne rien retirer** : la gestion mémoire est un cœur non optionnel, déjà sans option
   explicite dans `MIRAI` ; il n'existe aucun candidat soustractif.
2. **Considérer `VM_KMEM_SIZE` comme un levier d'image (Phase 7)**, pas de noyau : borner la
   carte kmem n'a de sens qu'une fois la cible embarquée définie, et il s'agit d'une
   restriction de politique, pas d'une réduction de surface.
3. **Ne pas figer** `KSTACK_PAGES`, `VM_LEVEL_0_ORDER` ni la taille de page sans mesure : ces
   réglages sont globaux et risqués, pour un gain nul sur la taille du noyau.

## 8. Limites

- La gestion mémoire n'a pas d'empreinte « binaire » isolable : elle est répartie dans
  `vm/`, compilée en standard. Les chiffres ci-dessus mesurent l'**état résident** (UMA,
  kmem), pas un coût de retrait.
- Le relevé porte sur la **cible QEMU actuelle** (8 Gio, mono-domaine). Les valeurs de kmem
  et de swap dépendront de l'image finale (Phase 7).
- Les leviers de *réglage* (§6) sont volontairement non mesurés par un build : ils ne
  relèvent pas d'une passe soustractive et n'affectent pas la taille livrée.
