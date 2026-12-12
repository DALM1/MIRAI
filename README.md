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
```

Le compte `mirai` dispose de `sudo` sans mot de passe pour automatiser cette voie.

Détails : [mirai-vm.sh](infrastructure/virtualization/qemu/mirai-vm.sh),
[phase0-provision.sh](infrastructure/virtualization/provision/phase0-provision.sh) et
[diagnostics kernel](documentation/kernel/diagnostics.md).
Procédure pas à pas complète : [phase0-install.md](documentation/phase0-install.md).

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
