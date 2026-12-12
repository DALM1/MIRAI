# MIRAI — Document d'architecture initial

Version 0.1 — 11 décembre 2026 — Phase 0
Base : FreeBSD 15.1-RELEASE (`releng/15.1`), licence BSD-2-Clause.

Ce document décrit la cible d'architecture **et** l'état réel en fin de Phase 0. Il
est volontairement séparé de la roadmap : la roadmap décrit *quand*, ce document
décrit *quoi* et *pourquoi*.

---

## 1. Objectif

Construire, par couches remplaçables et testables indépendamment, un système
d'exploitation orienté développement, cybersécurité, résilience et embarqué. Le fork
FreeBSD doit rester **maintenable** : chaque écart à l'amont doit être justifié,
documenté et réversible.

## 2. Modèle de découpage

Quatre zones, séparées par des frontières de privilège explicites :

```
┌──────────────────────────────────────────────────────────────────┐
│ DESKTOP            (non privilégié, utilisateur)                 │
│ compositor Wayland · shell Qt/QML · widgets · thèmes             │
└───────────────────────────┬──────────────────────────────────────┘
                            │  session utilisateur, pas de root
┌───────────────────────────┴──────────────────────────────────────┐
│ ORCHESTRATION      (non privilégié, utilisateur de service)      │
│ BEAM / OTP / Elixir — supervision, corrélation, politique        │
└───────────────────────────┬──────────────────────────────────────┘
                            │  API locale versionnée (socket Unix)
┌───────────────────────────┴──────────────────────────────────────┐
│ SERVICES NATIFS    (privilégiés, jetables, capacités Capiscum)   │
│ intégrité · audit · réseau · snapshots · récupération            │
└───────────────────────────┬──────────────────────────────────────┘
                            │  appels système / ioctl / devd
┌───────────────────────────┴──────────────────────────────────────┐
│ KERNEL FREBSD      (KERNCONF MIRAI, proche amont)                │
│ scheduler · mémoire · réseau · jails · Capsicum · ZFS            │
└──────────────────────────────────────────────────────────────────┘
```

Règles de traversée :

- La **BEAM ne tourne jamais en root.** Un service natif exécutant une action
  privilégiée est distinct de la BEAM qui la demande.
- Le **desktop ne parle jamais directement à un service privilégié** : il passe par
  l'orchestration ou par un broker d'API.
- Les composants privilégiés sont **stateless autant que possible** : état dans ZFS,
  journaux hors du composant, redémarrage trivial.

## 3. Stratégie kernel

- Configuration dédiée `kernel/config/MIRAI` (KERNCONF) dérivée de `GENERIC`.
- Principe : **soustractif avant additif**. On retire ce qui n'est pas nécessaire
  (drivers/pilotes inutiles à la cible, options de debug, périphériques non utilisés),
  ce qui réduit la surface d'attaque et permet de mesurer l'apport réel de chaque
  ajout ultérieur.
- Chaque écart par rapport à `GENERIC` est consigné dans
  `kernel/config/README` avec justification et impact mesuré (taille, boot, perf).
- Les modules loadables (`kernel/modules/`) sont préférés aux options statiques quand
  la fonctionnalité n'est pas nécessaire au boot.
- Patches (`kernel/patches/`) : un fichier par modification, nommé
  `NNNN-sujet-court.patch`, format `git format-patch`, prêt à être proposé en amont.
- **Toujours conserver un kernel de secours** et une entrée de boot de retour. Sur ZFS,
  cela passe par un *boot environment* (voir §6).

Cible de départ : la configuration doit produire un kernel qui **démarre de façon
reproductible** en VM, avec les options d'instrumentation (DDB, KDB) activées en build
de debug uniquement.

## 4. Couche d'orchestration (BEAM/OTP)

Arbre de supervision cible (Phase 2) :

```
system_supervisor
├── security_supervisor
│   ├── integrity_monitor
│   ├── audit_service
│   └── policy_service
├── network_supervisor
│   ├── network_monitor
│   └── connection_manager
├── storage_supervisor
│   ├── snapshot_manager
│   └── recovery_manager
└── system_supervisor_local
    ├── hardware_monitor
    ├── process_monitor
    └── service_manager
```

Invariants :

- **Un arbre de supervision = une frontière de défaillance.** Un service qui peut faire
  tomber le noeud (fuite mémoire, boucle bloquante) est isolé dans son propre noeud
  BEAM, supervisé par un `one_for_one`, jamais dans l'arbre principal.
- Une stratégie de redémarrage ne doit pas pouvoir **boucler indéfiniment** : chaque
  superviseur définit un seuil (`max_restarts`/`max_seconds`) et une escalade
  (dégradation, mise en quarantaine, alerte).
- La BEAM ne détient aucun privilège noyau. Les actions privilégiées passent par un
  service natif minimal dont l'interface est réduite et auditée.

### Contrat d'interface (figé — ADR-0007)

Principe : sockets Unix, messages **binaires, versionnés et validés**, jamais de
sérialisation ad hoc. Implémenté dans `Mirai.Protocol` (`runtime/beam/`) et consommé par
`Mirai.Native.Client`.

- Transport : `unix(4)` en `SOCK_SEQPACKET` pour préserver les frontières de message.
- Enveloppe : `magic | major | minor | type | flags | longueur | corps`.
- Validation systématique en entrée : taille, type, ranges. Un message invalide est
  rejeté et journalisé, jamais interprété « au mieux ».
- Chaque service a une **identité** (utilisateur système dédié, groupe) et un jeu de
  permissions minimal. Le socket a les droits du service, pas du monde.
- Versionnement explicite : un service refuse un major inconnu plutôt que de deviner.

L'arbre de supervision de cette phase est amorcé dans `runtime/beam/` : chaque groupe
(`security`, `network`, `storage`, `system_supervisor_local`) est un superviseur
`one_for_one` à intensité bornée, sous un unique `system_supervisor`.

### Identités et permissions par service (figé — ADR-0008)

L'orchestration n'est jamais privilégiée. Trois mécanismes rendent la frontière de
privilège **vérifiable** plutôt que déclarative :

- **Orchestration non privilégiée.** La BEAM tourne comme un utilisateur de service
  (`mirai`), membre d'un groupe partagé de services ; un démarrage en root est refusé
  (`Mirai.Runtime`).
- **Sockets détenues par le service.** Une socket de service est `root:mirai`, mode
  `0660`, dans `/var/run/mirai` (`root:mirai`, `0750`). Le service natif la crée en root
  au démarrage puis abandonne ses privilèges. Seul le groupe peut s'y connecter.
- **Vérification à la connexion.** `Mirai.Native.Service` déclare l'identité attendue de
  chaque service (`integrity`, `audit`, `network`, `storage`, `recovery`) et valide la
  socket avant toute connexion : présente, de type socket, sans aucun droit pour le monde,
  et jamais plus permissive que déclaré. Une socket absente ou non conforme est traitée
  comme une indisponibilité, jamais utilisée.

La mise en place côté système est scriptée (`system/services/identity-provision.sh`).

## 5. Modèle de confiance et de récupération

Définitions à figer précisément en Phase 3 :

- **État de confiance** : ensemble de composants dont l'empreinte mesurée correspond à
  une référence signée et dont la provenance est établie.
- Un **snapshot antérieur n'est pas sain par défaut** : il faut vérifier son intégrité,
  sa provenance et sa date de confiance avant restauration.
- Un **rollback ne supprime pas une persistance** située hors du composant restauré
  (home, `/var`, base de données, firmware, hors-ligne).

Flux de réponse à incident :

```
détection → capture de preuves → isolation → vérification de l'état de confiance
→ restauration/redéploiement → validation des dépendances → réintégration contrôlée
```

Règles opérationnelles : journaux d'audit **hors** du composant surveillé et hors du
système actif quand c'est possible ; sauvegardes non modifiables depuis le système
actif ; mode dégradé sûr si la confiance n'est pas rétablissable.

## 6. Boot, stockage et récupération

- **ZFS** pour la racine : checksums, compression, snapshots, et surtout *boot
  environments*.
- Snapshots de référence via `bectl` : un environnement `clean-baseline` correspond à
  la VM propre post-Phase 0. Toute modification risquée est précédée d'un nouvel
  environnement ; retour arrière par `bectl activate` + reboot.
- Au niveau de l'hôte, un snapshot `qemu-img` du disque de la VM donne une seconde
  couche de retour arrière, indépendante du système invité.
- Partitionnement : UEFI (ESP) + ZFS racine. Un kernel de secours reste bootable.

## 7. Environnement graphique (Phase 4)

- Protocole : **Wayland**.
- Compositor : **Sway** retenu (ADR-0009). Alternatives : **Wayfire** (candidat pour
  l'identité Wired/NERV), labwc, river, dwl. **Hikari est abandonné** — retiré des
  candidats. Hyprland est bêta sur FreeBSD : non retenu par défaut.
- Banc de dev : le noyau n'expose **ni KMS/DRM ni framebuffer** interrogeable → session
  **headless** (rendu logiciel **pixman**) exposée par **wayvnc** (ADR-0009). Le poste de
  production utilisera un vrai chemin KMS/DRM.
- Shell et applications : **Qt 6 / QML**, intégrés au compositor (pas de session
  séparée) pour garder la main sur le rendu et les transitions.
- Shell du banc de dev : composants Wayland natifs et thème centralisé sous
  `desktop/themes/mirai/` — barre `waybar`, terminal `foot`, lanceur `fuzzel`, notifications
  `mako`, verrou `swaylock`, fond animé `mirai-wallpaper` (ADR-0012). Les animations/GIFs
  sont confinés hors des zones de lecture et de saisie.
- Fond animé : client Wayland **maison** `mirai-wallpaper` (GTK3 + gtk-layer-shell), le banc
  n'exposant pas de GL/EGL (ADR-0011) ; repli `swaybg`.
- Limites connues à documenter : pas de HDR sur les compositors FreeBSD actuels ;
  partage d'écran WebRTC dépendant de PipeWire + `xdg-desktop-portal` ;
  `XWayland` pour les applications X11 historiques.
- Un **mode de secours** (shell minimal / TTY) doit rester joignable si le shell
  graphique échoue au démarrage.

Espaces de travail prévus : **WIRED** (bureau), **NERV** (supervision), **DEVELOPMENT**
(terminal, build, environnements isolés), **RECOVERY** (snapshots, diagnostic).

## 8. Compatibilité et environnements

Ordre de préférence, du plus sain au plus coûteux : natif FreeBSD → Linuxulator →
virtualisation (bhyve) → build distant → Wine. Chaque niveau est documenté avec ses
limites mesurées, jamais supposées.

## 9. Tests

- Tests automatisés par composant + tests de régression.
- **Scénarios de panne** explicites : arrêt brutal, délai, réponse invalide, perte de
  dépendance, limite de ressources.
- **Scénarios de compromission simulée** en laboratoire isolé (Phase 3 et 6), avec
  vérification que la récupération ne réintroduit pas la vulnérabilité.
- Tout changement de kernel ou de service critique est validé par un boot réel en VM.

## 10. État à la fin de la Phase 0

Réalisé :

- Arborescence de dépôt créée et initialisée sous Git.
- Licence BSD-2-Clause appliquée ; décisions fondatrices enregistrées (ADR-0001..0004).
- Chaîne de provisioning VM reproductible (QEMU/HVF, FreeBSD 15.1 aarch64).
- Socle de développement documenté et scripté (admin, SSH, toolchains).
- Installation FreeBSD 15.1 aarch64 dans la VM (UEFI + ZFS racine) exécutée
  sans écran via `/etc/installerconfig` (`mirai-vm.sh autoinstall`).
- Compte administrateur `mirai` + accès SSH par clé ; toolchains Git, C/C++,
  Python, Rust, Go, Erlang/Elixir installés.
- Environnement de boot `clean-baseline` créé (`bectl`) + snapshot qcow2 hôte.
- Passerelle de développement à distance (`mirai-dev.sh`) : la VM se pilote depuis
  l'hôte par SSH, sans console graphique (cf. ADR-0006).

La Phase 0 est close : le socle est reproductible et restaurable en une commande
(`mirai-vm.sh autoinstall` pour reconstruire, `mirai-vm.sh snapshot` pour figer un
état). La Phase 1 a démarré : le noyau `MIRAI` compile et démarre (installé à côté du
`GENERIC` packagé, cf. ADR-0005) ; prochaine étape, la première passe soustractive.


## 11. Questions ouvertes

1. ~~Compositor Wayland de départ : Sway ou Wayfire ?~~ **Tranché (ADR-0009 : Sway)** ;
   Wayfire reste candidat pour l'identité Wired/NERV.
2. Polarité des rôles : MIRAI comme produit grand public ou comme plateforme de
   recherche d'abord ? Cela change les priorités de la Phase 5.
3. Périmètre exact de ce qui est remonté en amont vs maintenu dans le fork.
