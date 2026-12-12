# MIRAI — Roadmap

Version 1.1 — 11 décembre 2026
Références corrigées : **FreeBSD 15.1-RELEASE** (support jusqu'au 31/03/2027,
branche `stable/15` jusqu'au 31/12/2029). `15.0-RELEASE` et `14.3-RELEASE` sont EOL.
Architecture de dev : **aarch64** (HVF natif) ; `x86_64` en cible secondaire.
Voir `documentation/decisions/DECISIONS.md` pour la justification de ces écarts.

Les durées sont des estimations de planification, pas des garanties.

---

## Vision

Construire un système d'exploitation modulaire basé sur FreeBSD, orienté
développement, cybersécurité, résilience et systèmes embarqués : kernel configuré puis
personnalisé, architecture de services supervisés par BEAM/OTP, sécurité/isolation/
récupération, environnement Wayland à identité visuelle originale, plateforme de
recherche en cybersécurité, et à terme des fondations réutilisables pour l'embarqué.

---

## Phase 0 — Initialisation du projet (jour 1)

**Objectif.** Environnement FreeBSD fonctionnel, reproductible, restaurable.

- [x] Structure de dépôt créée et initialisée sous Git
- [x] Licence et décisions fondatrices enregistrées
- [x] Chaîne de provisioning VM (QEMU/HVF) écrite
- [x] Script de socle de développement (admin, SSH, toolchains) écrit
- [x] Télécharger FreeBSD 15.1-RELEASE (aarch64) et vérifier les sommes
- [x] Installer FreeBSD dans la VM (UEFI, ZFS racine)
- [x] Configurer compte administrateur + SSH
- [x] Installer Git, Clang, CMake, Python, Rust, Erlang/Elixir
- [x] Rédiger le document d'architecture initial *(fait : `ARCHITECTURE.md`)*
- [x] Créer l'environnement de boot `clean-baseline` + snapshot disque

**Livrable.** VM opérationnelle, dépôt initialisé, base restaurable.

**Critère de réussite.** La VM démarre, le dépôt est initialisé, le retour à un état
propre est possible en une commande.

---

## Phase 1 — Kernel personnalisé (semaines 1-2)

**Objectif.** Comprendre la construction du kernel et produire une première version
personnalisée sans toucher prématurément aux mécanismes critiques.

- [x] Récupérer les sources correspondant à `releng/15.1`
- [ ] Étudier l'organisation du code source du kernel
- [x] Créer `KERNCONF MIRAI` (approche soustractive d'abord)
- [x] Compiler et démarrer sur ce kernel en VM
- [x] Préparer les outils de diagnostic et de debugging dans le dépôt (`MIRAI_DEBUG`, `diag`, crash dumps)
- [x] Harnais de mesure reproductible du noyau (`measure`, `tools/kernel-measure.sh`)
- [x] Valider en boot réel les outils de diagnostic et de debugging (DDB, KDB, dtrace)
- [x] Étudier les modules loadables *(fait : `documentation/kernel/modules.md`)*
- [x] Étudier scheduler, gestion mémoire, réseau *(fait : `documentation/kernel/scheduler.md`, `memory.md`, `network.md`)*
- [ ] Documenter chaque écart à `GENERIC` avec impact mesuré

Le socle est en place : sources `releng/15.1` dans `/usr/src`, `KERNCONF MIRAI` compilé
et démarré de façon reproductible, outils de diagnostic préparés et validés en boot réel
(`MIRAI_DEBUG`, `DDB`, DTrace, `diag`, crash dumps) et harnais de mesure (`measure`). Cinquante-six
passes soustractives sont faites, boots propres — instrumentation (`USB_DEBUG`,
`HID_DEBUG`), pilotes isolés (`em`, `axa`), 19 pilotes réseau filaire non-virtio
(−1 733 240 o), le support des plateformes SoC (97 pilotes `device` + 19 `options SOC_*`,
−1 914 192 o), les contrôleurs de bus absents (SATA, SD/MMC, MII, USB legacy, netmap,
audio, N1 SDP ; −1 015 448 o), les hyperviseurs non-QEMU et le stockage NVMe
(`pvscsi`/`vmx`/`hyperv`, `nvme`/`nvd` ; −355 176 o), les systèmes de fichiers optique et
réseau non montés (`CD9660`, suite NFS ; −1 114 640 o), les frameworks de bus de
plateforme FDT/SoC (`syscon`, `nvmem`, `hwreset`, `pwm`, `fdt_pinctrl`, `pl061`/`pl031`…
−45 880 o), le stockage amovible absent (`cd` optique, `umass` USB ; −78 824 o), les
interfaces réseau logicielles de tunnel (`gif`, `tuntap` ; −83 800 o), la pile SCSI/CAM
inutilisée (`virtio_scsi`, `scbus`, `da`, `pass` ; −493 336 o), les options de pile
réseau sans usage (SCTP, TOE, TFO, IPsec, 802.11 ; −218 296 o), les transports virtio
non utilisés (`virtio_mmio`, `virtio_scmi` ; −11 544 o), la compatibilité binaire
héritée (`COMPAT_FREEBSD32` + `COMPAT_FREEBSD11` à `14` ; −150 280 o), la
virtualisation de la pile réseau (`VIMAGE` ; −207 408 o), l'IPC System V
(`SYSVSHM`/`SYSVSEM`/`SYSVMSG` ; −83 880 o), les grappes RAID logicielles
(`GEOM_RAID` ; −203 176 o), le vidage mémoire réseau (`DEBUGNET`/`NETDUMP` ;
−80 504 o), les extensions PCI avancées (`PCI_HP`/`PCI_IOV` ; −8 016 o), le
délestage TLS noyau (`KERN_TLS` ; −105 736 o), la comptabilité de ressources
des prisons (`RACCT`/`RCTL` ; −30 008 o), l'audit de sécurité (`AUDIT` ; −177 976 o),
le cadre MAC (`MAC` ; −365 016 o), `procfs` (`PROCFS` ; −2 104 o), les
fonctions UFS optionnelles (`QUOTA`/`UFS_GJOURNAL`/`UFS_ACL`/`UFS_DIRHASH` ;
−79 584 o), les framebuffers non utilisés (`vt_efifb`/`vt_simplefb` ; −400 o),
le framework `iflib` devenu orphelin (−27 368 o), le bus I2C embarqué
(`iicbus`/`iic` ; −73 152 o), les modes d'amorçage alternatifs
(`MD_ROOT`/`LINUX_BOOT_ABI` ; −144 o), le framework d'extensibilité TCP inutilisé
(`TCP_HHOOK` ; −160 o), le support NUMA inerte sur la cible mono-domaine
(`NUMA` ; −608 o), le vidage mémoire chiffré non utilisé (`EKCD` ; −528 o), la
discipline PPS (`PPS_SYNC` ; −1 136 o), les chaînes de messages d'erreur étendus
(`EXTERR_STRINGS` ; −4 096 o), le cadre `stack(9)` (`STACK` ; −1 328 o), la
limitation de débit TX TCP héritée de la plateforme Azure (`RATELIMIT` ; −13 000 o), le
contournement d'errata CPU Cavium ThunderX, plateforme absente
(`THUNDERX_PASS_1_1_ERRATA` ; taille neutre, hot-path GICv3 allégé), la couche de
compatibilité Linux orpheline (`COMPAT_LINUXKPI` ; −310 992 o), le routage avancé
inutilisé (`ROUTE_MPATH`/`FIB_ALGO` ; −17 800 o), la décompression XZ orpheline
(`device xz` ; −6 984 o), l'extension temps-réel POSIX P1003.1B orpheline
(`_KPOSIX_PRIORITY_SCHEDULING` ; −1 216 o), la pseudo-interface réseau 802.1Q
(`device vlan` ; −68 272 o), le générateur aléatoire matériel Armv8.5 RNDR non exposé
par la cible (`device armv8_rng` ; −888 o), le schéma de partitionnement hérité
disklabel BSD (`GEOM_PART_BSD` ; −2 192 o), le chargeur de firmware noyau
`firmware(9)` orphelin (`device firmware` ; −6 200 o) et le schéma de partitionnement
MBR (DOS) orphelin (`GEOM_PART_MBR` ; −2 040 o), le cadre de pseudo-systèmes de
fichiers orphelin depuis le retrait de `PROCFS` (`PSEUDOFS` ; −8 192 o), la pile
IPv6 retirée au profit d'une cible IPv4 seule (`INET6` ; −381 528 o), le système
de fichiers en mémoire non monté (`TMPFS` ; −83 104 o), la famille UFS/FFS non
montée (`FFS`/`SOFTUPDATES` ; −371 936 o), le framework Flattened Device Tree
inutilisé, la cible démarrant en ACPI (`FDT` ; −235 544 o), les frameworks de
plateforme embarquée devenus orphelins après ce retrait (`clk`/`phy`/`regulator` ;
−91 696 o) et les périphériques de plateforme virt déclarés mais non exercés
(`acpi_ged`/`armv8crypto` ; −8 184 o), le pilote SMBIOS non consommé
(`smbios` ; −1 280 o) ; le
noyau est passé de 18 590 360 à 7 815 232 o (−10 775 128 o, −57,9 %).
La suite retire, mesurés, les éléments inutiles à la cible (voir `kernel/config/README.md`,
« Passes soustractives »).

L'étude des modules loadables est faite **et suivie d'effet** : le noyau reste à 7 815 232 o
(31 `device`, 33 `options`), et `/boot/kernel.MIRAI/` est passé de 663 `.ko` (≈ 39 Mo) à
**30 `.ko` (7,1 Mo, ≈ −35 Mo)** par `MODULES_OVERRIDE="zfs acl_nfs4 xdr hid virtio"`, boot
réel validé (mêmes 7 modules chargés). Convertir un `device` statique en module ne réduit pas
l'empreinte livrée ; le gisement réel (« mini-root ») était l'ensemble de modules non filtré,
désormais traité par liste minimale au build (`documentation/kernel/modules.md` §8).

**Livrable.** Un kernel identifiable, compilable, démarrant de façon reproductible.

**Règle.** Kernel de secours + moyen de retour disponible avant tout changement.

---

## Phase 2 — Architecture BEAM / OTP (semaines 2-4)

**Objectif.** Superviseur système supervisant des services non critiques.

- [x] Application OTP dédiée
- [x] Arbres de supervision et frontières de défaillance
- [x] Stratégies de redémarrage et seuils d'escalade
- [x] API de communication avec les services natifs (socket Unix)
- [x] Format de message **versionné et validé**
- [x] Identités et permissions par service ; **BEAM jamais en root**
- [x] Tests de panne : arrêt, délai, réponse invalide, perte de dépendance

Les fondations sont dans `runtime/beam/` (application `:mirai`, contrat `Mirai.Protocol`
figé par ADR-0007, arbre de supervision `system_supervisor`, gestionnaire de connexion
`Mirai.Native.Connection` à reprise bornée). Les tests de panne — arrêt, délai, réponse
invalide, perte de dépendance — sont couverts, y compris le rejet d'une enveloppe
invalide sans crash. Le modèle d'identités et de permissions par service est figé
(ADR-0008) et appliqué côté orchestration : refus du root (`Mirai.Runtime`), registre
d'identités et vérification des sockets avant connexion (`Mirai.Native.Service`),
provisioning système (`system/services/identity-provision.sh`). Reste à écrire le premier
service natif FreeBSD (utilisateur système dédié, entrée en Capsicum).

**Livrable.** Superviseur capable de détecter une défaillance et de déclencher une
récupération contrôlée.

---

## Phase 3 — Sécurité et récupération (semaines 4-6)

**Objectif.** Architecture de confiance et de récupération après incident.

- [ ] Définir précisément « état de confiance »
- [ ] Vérification d'intégrité
- [ ] Journaux de sécurité séparés du composant surveillé
- [ ] Sauvegardes non modifiables depuis le système actif
- [ ] Snapshots ZFS et procédures de restauration
- [ ] Scénarios de compromission simulée
- [ ] Vérifier qu'une restauration ne réintroduit pas une configuration vulnérable
- [ ] Mode dégradé sûr si la confiance n'est pas rétablie

**Livrable.** Démonstration détection → confinement → restauration d'un service
compromis, en laboratoire.

**Gardes-fous.** Un snapshot antérieur n'est pas sain par défaut. Un rollback ne
supprime pas une persistance hors du composant restauré.

---

## Phase 4 — Environnement graphique Wayland (semaines 5-8)

**Objectif.** Environnement original, léger, utilisable.

- [x] Installer et tester une session Wayland sur FreeBSD 15.1 *(fait : session Sway
  headless + wayvnc, `desktop/compositor/session-headless.sh`, `mirai-dev.sh gui`)*
- [x] Vérifier pilotes graphiques et accélération matérielle *(fait : aucun KMS/DRM —
  `/dev/dri` et `/dev/fb0` absents ; `vt(4)` + `virtio_gpu` sans mode-setting → rendu
  logiciel **pixman**)*
- [x] Sélectionner et tester un compositor (**Sway / Wayfire** ; Hikari abandonné)
  *(fait : **Sway** 1.12 testé en backend headless)*
- [x] Première application Qt/QML *(fait : console de télémétrie `mirai-dash`, Qt6 /
  Qt Quick ; relevés partagés avec la barre d'état via `status.sh` ; saisie
  (fcitx5) pilotable dans l'application ; `desktop/widgets/mirai-dash/`)*
- [x] Définir les composants du shell *(fait : barre `waybar`, terminal `foot`, lanceur
  `fuzzel`, notifications `mako`, verrou `swaylock`, fond animé `mirai-wallpaper` ;
  `desktop/themes/mirai/` — ADR-0012)*
- [x] Créer thème et système de design *(fait : palette Wired/NERV, animations/GIFs
  confinés hors des zones de lecture ; `desktop/themes/mirai/` — ADR-0011, ADR-0012)*
- [x] Mesurer performances et consommation mémoire *(fait : harnais
  `tools/session-measure.sh` + `mirai-dev.sh session-measure` — empreinte RSS/VSZ et
  coût CPU par processus de la session (sway, waybar, fcitx5, wayvnc, mako,
  `mirai-wallpaper`, `mirai-dash`) et mémoire système ; relevé de référence dans
  [`README.md`](../../README.md))*
- [ ] Mode de secours si le shell graphique échoue

Espaces : **WIRED**, **NERV**, **DEVELOPMENT**, **RECOVERY**.

**Livrable.** Premier bureau à identité cohérente, performances mesurées.

---

## Phase 5 — Compatibilité et environnement de développement (semaines 8-11)

**Objectif.** Système utile pour le développement logiciel.

Écosystèmes : C/C++, Rust, Python, Erlang/Elixir, Node.js, Java, Go.

- [ ] Privilégier le natif FreeBSD
- [ ] Étudier et tester Linuxulator, documenter ses limites
- [ ] Étudier Wine pour certaines applications Windows
- [ ] Virtualiser (bhyve) quand la compatibilité directe n'est pas réaliste
- [ ] Environnements de build distants si SDK propriétaires nécessaires
- [ ] Gestionnaire de paquets (pkg / pkgbase) et gestionnaire de services
- [ ] Système de mise à jour signé
- [ ] Environnements isolés

**Livrable.** Environnement de développement stable, stratégie de compatibilité
documentée.

---

## Phase 6 — Recherche en cybersécurité (semaines 11-14)

**Objectif.** Laboratoire défensif et offensif, pour tests autorisés.

Défensif : analyse comportementale, surveillance réseau, détection d'anomalies,
analyse des processus, corrélation d'événements, réponse aux incidents.
Offensif : reverse engineering, analyse de binaires et de protocoles, débogage,
tests d'intrusion **autorisés**, environnements isolés.

- [ ] Profils de sécurité et permissions
- [ ] Intégration progressive d'outils éprouvés
- [ ] Isolation des environnements de test
- [ ] Laboratoires reproductibles
- [ ] Journaux d'audit
- [ ] Tests des limites de confinement

**Livrable.** Environnement de recherche isolé, documenté, reproductible.

---

## Phase 7 — Industrialisation et distribution (à partir de la semaine 14)

- [ ] Image d'installation
- [ ] Installateur
- [ ] Documenter démarrage et partitionnement
- [ ] Mises à jour signées
- [ ] Gestion des versions
- [ ] Tests automatisés
- [ ] Tester les procédures de rollback
- [ ] Documenter les configurations matérielles supportées
- [ ] Notes de version
- [ ] Politique de sécurité et de divulgation des vulnérabilités

**Livrable.** Première version distribuable, installation/mise à jour/récupération
documentées.

---

## Phase ultérieure — Systèmes embarqués

À ne démarrer qu'après stabilisation des fondations.

Pistes : portage et validation ARM64, tests sur cartes embarquées, communication
sécurisée inter-appareils, supervision et télémétrie, simulations de défaillance,
intégration à des contrôleurs dédiés.

Pour un VTOL ou tout système physique critique :

- Ne pas confier les boucles de contrôle de vol à la BEAM standard.
- Séparer le contrôle temps réel critique du système généraliste (RTOS/contrôleur
  dédié, assurance de sécurité appropriée).
- Tester d'abord en simulation et en laboratoire.
- Prévoir des états sûrs en cas de perte de communication ou de défaillance logicielle.

---

## Priorités

| Priorité | Élément |
| --- | --- |
| P0 | Base FreeBSD reproductible |
| P0 | Kernel personnalisé qui démarre |
| P1 | API système et séparation des privilèges |
| P1 | Superviseur BEAM |
| P1 | Sécurité et récupération |
| P2 | Wayland et compositor |
| P2 | Shell Qt/QML |
| P3 | Compatibilité Linux |
| P3 | Outils de recherche en cybersécurité |
| P4 | Portage embarqué |

---

## Ressources

- FreeBSD — téléchargements : https://www.freebsd.org/where/
- FreeBSD Handbook : https://docs.freebsd.org/en/books/handbook/
- FreeBSD Developer's Handbook : https://docs.freebsd.org/en/books/developers-handbook/
- Sources FreeBSD : https://git.freebsd.org/src.git
- Elixir : https://elixir-lang.org/docs.html
- Qt 6 : https://doc.qt.io/qt-6/
- Wayland : https://wayland.freedesktop.org/

## Philosophie de pilotage

Ne pas chercher le système le plus impressionnant en trois semaines. Construire un
système dont chaque composant peut être remplacé, testé, isolé et restauré
indépendamment. Commencer par la base FreeBSD et un kernel reproductible, ajouter
BEAM comme couche de supervision, puis la sécurité et la récupération. Le bureau
Wayland peut avancer en parallèle une fois la base système stable.
