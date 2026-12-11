# Journal des décisions (ADR)

Format volontairement léger : contexte → décision → justification → conséquences.
Toute révision d'une décision se fait par un nouvel enregistrement qui la
remplace explicitement.

---

## ADR-0001 — Nom du projet : MIRAI

- **Date** : 11 décembre 2026
- **Statut** : accepté

**Contexte.** Le nom devait servir de dépôt, de namespace binaire et d'identité produit.

**Décision.** Nom de projet **MIRAI** (未来). Le suffixe produit `OS` est réservé au
branding (nom commercial complet : « MIRAI OS »). Dépôt `mirai`, préfixe d'image
`MIRAI-<version>-RELEASE-<arch>`.

**Conséquences.** Le chemin de dépôt, les noms d'image et les chemins d'installation
utilisent `mirai` en minuscules ; le branding visible utilise « MIRAI OS ».

---

## ADR-0002 — Licence : BSD-2-Clause

- **Date** : 11 décembre 2026
- **Statut** : accepté

**Contexte.** MIRAI est un fork de FreeBSD et doit pouvoir remonter des patches au
dépôt amont.

**Décision.** **BSD-2-Clause** pour l'ensemble du code original du projet, patches
kernel inclus.

**Justification.** Compatibilité ascendante avec le coeur FreeBSD (BSD-2-Clause) :
aucune friction pour l'absorption d'un patch MIRAI dans `src.git`. Compatible avec
l'usage de composants sous BSD/MIT/Apache dans le userland et les ports.

**Conséquences.** Les contributions tierces doivent être compatibles BSD-2-Clause ou
d'une licence plus permissive. Un composant sous copyleft fort ne peut pas être lié au
coeur ; il est confiné à un port ou un environnement isolé.

---

## ADR-0003 — Base système : FreeBSD 15.1-RELEASE

- **Date** : 11 décembre 2026
- **Statut** : accepté

**Contexte.** Il faut une base RELEASE supportée, avec un écosystème ports et Wayland
utilisable, et une branche `releng` stable pour les patches.

**Décision.** **FreeBSD 15.1-RELEASE** (`releng/15.1`) comme référence initiale.

**Justification.**
- `15.1-RELEASE` est supportée jusqu'au **31 mars 2027** ; `15.0-RELEASE` (décembre 2025)
  est EOL depuis le 30 septembre 2026, `14.3-RELEASE` depuis juin 2026.
- La branche `stable/15` est supportée jusqu'au **31 décembre 2029**, ce qui donne une
  cible de maintenance longue pour le fork.
- 15.x apporte `pkgbase` (système de base packagé) et fait de **arm64 une plateforme
  Tier-1**, ce qui sert directement la phase embarquée.
- Alternative écartée : `14.5-RELEASE` (support jusqu'au 30 juin 2027), plus
  conservatrice mais en retard sur arm64 et `pkgbase`. Elle reste une base de repli si
  un composant critique s'avère cassé sur 15.1.

**Conséquences.** Toute vérification de maturité d'un composant se fait sur 15.1/15.x.
Une montée vers `15.2-RELEASE` sera évaluée après publication.

---

## ADR-0004 — Architecture de la VM de développement : aarch64 + HVF

- **Date** : 11 décembre 2026
- **Statut** : accepté

**Contexte.** Le poste de développement est un Mac Apple Silicon (`arm64`), 8 coeurs,
16 Go. La roadmap initiale prévoyait `x86_64`.

**Décision.** La VM de développement quotidienne est **FreeBSD 15.1 aarch64 sous QEMU
avec l'accélération HVF** (virtualisation matérielle native). `x86_64` reste une cible
de validation et de cross-compilation, via une VM secondaire ou du cross-build.

**Justification.**
- Sur Apple Silicon, un invité `x86_64` n'a **aucune** accélération possible : émulation
  TCG complète. Une compilation de kernel ou d'un gros port devient 5 à 10 fois plus
  lente, ce qui est incompatible avec une boucle de développement saine.
- `arm64` est **Tier-1** sur FreeBSD 15.x, donc pleinement supporté (kernel, ports,
  Wayland).
- L'architecture embarquée visée en phase ultérieure est justement ARM64 : développer
  nativement sur la cible finale supprime une classe entière de bugs.

**Conséquences.** Les configurations `KERNCONF` et les patches doivent rester
architecturables pour les deux architectures. Le support `x86_64` est traité comme une
cible de première classe au niveau des sources, mais pas du cycle de dev quotidien.

---

## ADR-0005 — Noyau personnalisé sur base `pkgbase` : installation à côté

- **Date** : 11 décembre 2026
- **Statut** : accepté

**Contexte.** FreeBSD 15.x installe la base via paquets (`FreeBSD-kernel-generic`).
`make installkernel` refuse d'écraser `/boot/kernel` pour ne pas désynchroniser la base
de paquets. De plus, la règle de la Phase 1 impose un noyau de secours bootable.

**Décision.** Le noyau `MIRAI` est installé **en parallèle** sous `/boot/kernel.MIRAI`
(`make installkernel KERNCONF=MIRAI INSTKERNNAME=kernel.MIRAI`), le `GENERIC` packagé
restant intact dans `/boot/kernel`. Le chargeur démarre `MIRAI` par défaut via
`kernel="kernel.MIRAI"`, avec repli sur `GENERIC` détecté automatiquement.

**Justification.**
- Respecte l'intégrité de la base de paquets (`pkg`) : aucune fausse synchronisation.
- Fournit nativement le noyau de secours exigé, sans outil supplémentaire : le menu du
  chargeur (`kernels_autodetect`) liste les deux entrées.
- Le retour arrière est aussi couvert par les environnements de boot ZFS.

**Conséquences.** La base packagée n'est jamais modifiée par un build local ; les mises à
jour de paquets restent sûres. Un noyau `MIRAI` promu doit être réinstallé sous le même
nom à chaque itération. La promotion éventuelle du noyau `MIRAI` comme noyau « base »
(via un paquet) sera traitée dans une phase ultérieure.

---

## ADR-0006 — Développement à distance sans console graphique

- **Date** : 11 décembre 2026
- **Statut** : accepté

**Contexte.** Le poste graphique (Phase 4) n'existe pas encore ; il faut néanmoins
développer sur MIRAI OS de façon confortable, sans dépendre de la console VNC.

**Décision.** La VM est pilotée depuis l'hôte par SSH via une passerelle dédiée,
`mirai-dev.sh`, qui expose des routines nommées d'après la culture populaire :
- **faraday** — transfert : synchronisation du dépôt hôte → VM (`rsync`).
- **delamain** — concierge : exécution de commandes à distance.

Le compte de développement `mirai` dispose de `sudo` sans mot de passe
(`/usr/local/etc/sudoers.d/10-mirai-dev`) pour permettre l'automatisation.

**Justification.** SSH est déjà la voie d'accès prouvée (installation et provisioning
sans écran). Un `rsync` plus un canal d'exécution couvrent tout le cycle
édition → transfert → build → test, sans session graphique.

**Conséquences.** Le poste de développement est utilisable dès maintenant, y compris pour
compiler le noyau (`mirai-dev.sh kernel`). Une session graphique (Wayland) viendra en
Phase 4 sans invalider cette voie, qui restera le chemin d'automatisation.

---

## ADR-0007 — Contrat d'interface BEAM ↔ services natifs

- **Date** : 11 décembre 2026
- **Statut** : accepté

**Contexte.** La BEAM ne détient aucun privilège noyau ; toute action privilégiée passe
par un service natif. Il faut figer le format des échanges **avant** d'écrire les
services, sinon chaque service inventera sa sérialisation.

**Décision.** Les échanges BEAM ↔ service natif utilisent une socket `unix(4)` en
`SOCK_SEQPACKET` (un datagramme = un message) et une enveloppe binaire versionnée :

```
magic | major | minor | type | flags | length | body
  4 o     1 o     1 o    2 o    2 o      4 o     N octets
```

Règles de validation, toutes **rejetantes** :

- `magic` (`"MIRI"`) et `major` vérifiés — un major inconnu est refusé, jamais deviné ;
- les bits de `flags` hors masque connu sont réservés et doivent être nuls ;
- `length` doit égaler la taille réelle du corps ; un corps dépassant la taille
  maximale (1 Mio) est refusé à l'encodage ;
- `type` est un entier brut : la validation sémantique appartient au service
  destinataire ;
- aucune enveloppe invalide n'est interprétée « au mieux » : elle est rejetée et
  journalisée.

**Justification.** `SOCK_SEQPACKET` préserve les frontières de message sans flux à
recomposer ; l'enveloppe explicite rend le versionnement et le rejet stricts possibles,
ce qui est la condition d'une frontière de privilège fiable.

**Conséquences.** Le contrat est implémenté dans `Mirai.Protocol`
(`runtime/beam/`) et consommé par `Mirai.Native.Client`. `SOCK_SEQPACKET` sur socket
`AF_UNIX` est disponible sur FreeBSD (cible) mais pas sur Darwin (hôte de dev) : les
tests qui en dépendent sont exclus là où le type est absent. Le modèle d'identités et de
permissions par service — utilisateur système dédié, socket non accessible au monde — qui
complète ce contrat est figé par l'ADR-0008.

---

## ADR-0008 — Identités et permissions par service

- **Date** : 11 décembre 2026
- **Statut** : accepté

**Contexte.** ADR-0007 a figé le *format* des échanges BEAM ↔ service natif, mais pas le
*modèle d'identités*. Or la frontière de privilège n'existe que si elle est bornée des
deux côtés : une orchestration privilégiée, ou une socket accessible au monde, annule la
séparation que les services natifs sont censés matérialiser.

**Décision.** Trois règles, appliquées ensemble :

1. **L'orchestration n'est jamais privilégiée.** La BEAM tourne comme un utilisateur de
   service non privilégié (`mirai`), membre d'un groupe partagé de services. Un démarrage
   en root est refusé (`Mirai.Runtime.verify_privilege/1`, invoqué au démarrage OTP).
2. **Chaque socket appartient à un service, pas au monde.** Une socket de service est
   détenue `root:<groupe de services>` avec le mode `0660` : seul le groupe peut s'y
   connecter. Le répertoire `/var/run/mirai` est `root:<groupe>`, mode `0750`. Le service
   natif crée la socket en root au démarrage, puis **abandonne ses privilèges**.
3. **L'orchestration vérifie ce à quoi elle se connecte.** `Mirai.Native.Service`
   déclare l'identité attendue de chaque service et valide la socket *avant* connexion :
   présente, de type socket, sans aucun droit pour le monde (`mode & 0o007 == 0`), et
   jamais plus permissive que déclaré. Une socket absente ou non conforme est traitée
   comme une indisponibilité, jamais utilisée.

**Justification.** Le moindre privilège est une propriété *vérifiée*, pas une intention :
en contrôlant le groupe propriétaire, le mode de la socket et l'identité du processus
appelant, on borne ce que l'orchestration peut atteindre même si un composant est
détourné. Le refus du root côté BEAM empêche un orchestrateur compromis d'élargir la
surface au-delà des services déclarés.

**Conséquences.** Le modèle est implémenté côté orchestration dans `Mirai.Runtime` et
`Mirai.Native.Service` (`runtime/beam/`), et posé côté système par
`system/services/identity-provision.sh` (groupe partagé, répertoire des sockets). Chaque
service natif déclaré possède un chemin de socket stable sous `/var/run/mirai`. La
création de l'utilisateur système dédié par service (`_mirai_<service>`) et l'entrée en
Capsicum sont rattachées à l'implémentation du premier service natif, qui reste à écrire.

---

## Différés (à traiter dans une phase ultérieure)

- **ADR à venir — Compositor Wayland.** Candidats : Sway, Wayfire, labwc, river, dwl.
  **Hikari est abandonné** et retiré des candidats. Hyprland est en qualité bêta sur
  FreeBSD, donc non retenu par défaut.
- **ADR à venir — Comportement en cas de non-respect du budget mémoire** (cible VM 8-12 Go).
- **ADR à venir — Politique de divulgation des vulnérabilités** (phase 7).
