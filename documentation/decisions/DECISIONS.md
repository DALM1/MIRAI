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

## ADR-0009 — Compositor Wayland : Sway (et affichage headless sur le banc de dev)

- **Date** : 12 décembre 2026
- **Statut** : accepté

**Contexte.** La Phase 4 doit fournir un environnement Wayland. Le banc de développement
(aarch64 sous QEMU/HVF) n'expose **ni KMS/DRM** (`/dev/dri` absent) **ni framebuffer**
(`/dev/fb0` absent) : le noyau ne fournit que `vt(4)` adossé à `virtio_gpu`, sans
mode-setting, et l'arbre 15.1 ne contient pas de pilote DRM pour virtio-gpu. Un compositor
Wayland à backend DRM y est donc irréalisable.

**Décision.** Retenir **Sway** comme compositor de départ (maturité, empreinte réduite,
base wlroots). Sur le banc de développement, faire tourner la session en backend
**headless** avec rendu logiciel **pixman**, exposée en VNC par **wayvnc** (port hôte
`MIRAI_WAYVNC_PORT`, défaut 5902 → port 5900 de la VM). Le socle est
`desktop/compositor/session-headless.sh`, piloté par `mirai-dev.sh gui`.

**Justification.** Sway est stable sur FreeBSD 15.1 et wlroots fournit un backend headless
sans périphérique graphique : c'est la seule voie praticable sans KMS/DRM. Wayfire, plus
lourd et orienté effets, est écarté pour le socle initial (il reste candidat pour
l'identité Wired/NERV). Le chemin headless + VNC découple le développement du poste
graphique final.

**Conséquences.** Le rendu est **logiciel** (aucune accélération GPU) : les mesures de
performance devront être refaites sur cible matérielle à backend DRM. Le poste de
production (utilisateur non privilégié, KMS/DRM réel) reste à construire ; cet ADR ne fige
que le compositor et le mode de développement.

---

## ADR-0010 — Gestionnaire de paquets : pacman (ALPM) via un pont depuis pkg(8)

- **Date** : 12 décembre 2026
- **Statut** : accepté

**Contexte.** Le poste doit disposer d'un gestionnaire de paquets natif. Le parc binaire de
la base reste celui de FreeBSD, distribué en paquets `.pkg` (manifeste `+MANIFEST`, dépôt
`FreeBSD-ports`) et administré par `pkg(8)`. Le choix retenu se porte sur **pacman**
(libalpm). Faire cohabiter deux gestionnaires sur la même arborescence `/usr/local` serait
une source de conflits.

**Décision.** **pacman** (port `sysutils/pacman`, libalpm) devient le gestionnaire de
paquets de MIRAI, adossé à un **pont de format** :

- `pkg2alpm.py` traduit un `.pkg` FreeBSD en `.pkg.tar.zst` ALPM (arborescence + `.PKGINFO`) ;
- `mirai-repo.sh` télécharge la **clôture de dépendances** (`pkg fetch -d`, résolue par
  `pkg rquery '%dn'`), traduit les paquets de la clôture et publie la base du dépôt local
  **`[mirai]`** (`repo-add`) ;
- `mirai-pacman.sh` est le point d'entrée : régénère le dépôt, installe `pacman.conf`,
  recharge la base (`-Sy`) puis délègue à `pacman` ;
- pacman **installe sous un préfixe dédié** (`RootDir = /usr/local/pacman`) : base, cache
  et journal ne croisent pas ceux de `pkg(8)`.

**Justification.** Le parc FreeBSD est réutilisé tel quel — aucune recompilation, la
compatibilité est maximale. Le dépôt local est **reconstruit à neuf** à chaque exécution
(idempotent) et ne publie que les paquets réellement demandés et leurs dépendances. Le
préfixe séparé rend la cohabitation avec `pkg(8)` non destructive. Les signatures sont
désactivées (`SigLevel = Never`) : le dépôt est local et non signé.

**Conséquences.** Les binaires restent des binaires **FreeBSD** : seule l'enveloppe est
traduite — ce n'est **pas** un miroir du dépôt Arch. Les scripts `pkg` (`+INSTALL`,
`+POST_INSTALL`) ne sont pas traduits (le post-install n'est pas rejoué). Le dépôt n'est ni
complet ni signé : signature et miroir partiel sont différés. Usage : `README.md`, section
« Gestionnaire de paquets (pacman) ».

---

## ADR-0011 — Fond d'écran animé par client Wayland natif (absence de GL/EGL)

- **Date** : 12 décembre 2026
- **Statut** : accepté

**Contexte.** L'identité visuelle exige un **fond d'écran animé**. Les outils usuels
(`swww`, `mpvpaper`, `swaybg` animé) reposent sur GL/EGL ou des protocoles absents ici. Or
le banc n'expose **aucune accélération GL/EGL** effective : rendu **logiciel** (`pixman`),
sans KMS/DRM (ADR-0009). `swww` et `mpvpaper` sont donc inutilisables.

**Décision.** Écrire un **client Wayland natif** maison, `desktop/shell/mirai-wallpaper.c`
(C, **GTK3 + gtk-layer-shell**), qui affiche `wallpaper.png` en **couche de fond**
(layer-shell `background`) et **anime** `wallpaper.gif`. Il est compilé **dans la VM** par
`desktop/shell/build.sh` (pour la cible, pas pour l'hôte). En l'absence du binaire, la
session retombe sur `swaybg` (fond statique).

**Justification.** `gtk-layer-shell` fonctionne sous `pixman` **sans** GL/EGL : c'est la
seule voie qui satisfasse l'animation demandée sur ce banc. Un composant maison reste
maîtrisé (thème, cadence) et évite une dépendance graphique lourde. Le repli sur `swaybg`
garantit qu'une absence de binaire ne bloque pas la session.

**Conséquences.** Deux dépendances de plus dans la VM (`gtk3`, `gtk-layer-shell`) et un
composant à maintenir. Sur un poste de production à KMS/DRM réel, un fond animé accéléré
(`swww`/`mpvpaper`) redeviendra préférable ; ce client reste valide en repli.

---

## ADR-0012 — Identité visuelle du shell et animations (Wired × NERV)

- **Date** : 12 décembre 2026
- **Statut** : accepté

**Contexte.** L'interface doit être « la plus futuriste possible tout en restant
parfaitement utilisable ». Il faut donc une **direction artistique** — *Serial Experiments
Lain* (le Wired) × *Evangelion / NERV* (instrumentation, alertes lisibles) — et des
**animations/GIFs**, sans que les effets nuisent à la lisibilité ou à l'interaction.

**Décision.** Une identité visuelle centralisée sous `desktop/themes/mirai/`, avec :

- **Palette** : `void #06070A`, **orange NERV** `#FF6A00`, **ambre** `#FF9E00`, **cyan
  Wired** `#22D3EE`, **alerte** `#E2231A`, `fg #E6E9EE`, `dim #4B5563`.
- **Animations/GIFs confinés** à des zones **non bloquantes** : widgets **waybar** animés
  (`custom/wired`, `custom/eq`, `custom/scan`, `brandpulse`, alimentés par `status.sh
  anim`), fond animé (ADR-0011), et une **console d'ambiance MAGI** dédiée (`magi.sh`,
  fenêtre `foot`) qui n'occupe aucune place utile du bureau.
- **Alertes lisibles** (principe NERV) : notifications `mako` et écran de verrouillage
  `swaylock` reprennent la palette (anneau orange, cyan en vérification, rouge en échec).
- **Style centralisé et rejouable** : un seul répertoire de thème, référencé par
  `sway.conf` (barre, fond, notifications, verrou, raccourcis).

**Justification.** « Futuriste tout en restant utilisable » se traduit par une règle simple :
**l'animation ne prend jamais le focus ni une zone de lecture**. Elle vit dans la barre, le
fond et une fenêtre d'ambiance explicitement ouverte ; le reste (terminal, lanceur) reste
sobre et lisible. La centralisation du thème garantit cohérence et reprise.

**Conséquences.** Le thème dépend de `waybar`, `foot`, `fuzzel`, `mako`, `swaylock` et du
fond animé (GTK3 + gtk-layer-shell). Toute évolution de la palette se fait en un point. La
direction artistique est une **couche de style et d'ambiance** au-dessus des composants
(Sway reste le compositor) ; le rendu étant logiciel sur le banc, la cadence des animations
est volontairement modérée.

---

## ADR-0013 — Support multilingue : latin, cyrillique, japonais, chinois

- **Date** : 12 décembre 2026
- **Statut** : accepté

**Contexte.** MIRAI doit **afficher et saisir** du texte en latin, cyrillique, japonais et chinois.
Cela suppose trois choses : une couverture de polices pour ces écritures, une locale UTF-8 de session,
et une **méthode de saisie** (IME) pour le japonais et le chinois — le latin et le cyrillique se tapent
avec le bon agencement de clavier.

**Décision.** Centraliser le support sous `desktop/i18n/`, appliqué par `setup-i18n.sh` (idempotent,
en root) :

- **Polices** : Noto — `noto-basic` (latin, cyrillique, symboles) et `noto-jp` / `noto-sc` / `noto-tc`
  / `noto-kr` (CJK) — assemblées en une pile unique par un *drop-in* fontconfig installé en
  `/usr/local/etc/fonts/conf.d/99-mirai.conf`, qui couvre `monospace`, `sans-serif` et `serif` et
  ajoute un repli sensible à la langue (`ja`, `zh-cn`, `zh-tw`).
- **Locale** : les locales UTF-8 (`en_US`, `ja_JP`, `zh_CN`, `ru_RU`) **sont déjà fournies par la base
  FreeBSD** (`/usr/share/locale`) ; aucune génération (`localedef`) n'est nécessaire. La session
  sélectionne la locale via `MIRAI_LANG` (défaut `en_US.UTF-8`) dans `session-headless.sh`, qui exporte
  aussi `MM_CHARSET=UTF-8`.
- **Saisie** : `fcitx5` (avec `fcitx5-gtk3`) et les moteurs `anthy` (japonais) et `pinyin` (chinois,
  `zh-fcitx5-chinese-addons`), plus `xkeyboard-config`. Un profil fcitx5 pose quatre moteurs (clavier
  US, clavier RU, anthy, pinyin) et fait de `keyboard-us` le moteur par défaut.
- **Intégration à la session** : `sway.conf` lance `fcitx5 -d` et `session-headless.sh` exporte
  `GTK_IM_MODULE` / `QT_IM_MODULE` / `XMODIFIERS` / `INPUT_METHOD=fcitx`, afin que l'IME partage le bus
  de session D-Bus créé pour la session et que tous les clients s'y connectent.
- **Rendu** : les polices de repli sont câblées explicitement dans le terminal (`foot.ini`, liste
  fontconfig) et la barre (`waybar/style.css`, liste `font-family`).
- **Indicateur IME** : la barre expose un module `custom/ime` (alimenté par `status.sh ime` /
  `ime-next`) qui affiche l'état de fcitx5 — `A` en saisie directe, ou le glyphe du moteur actif
  (`あ`, `中`, `RU`) en couleur. Clic gauche : bascule ; clic droit : moteur suivant.

**Justification.** Les locales UTF-8 étant déjà dans la base, le coût se limite aux polices (couverture
d'affichage) et à fcitx5 (couverture de saisie). Une pile fontconfig unique évite de configurer chaque
application séparément. Lancer fcitx5 depuis la session — plutôt qu'un script de connexion distinct —
garantit qu'il partage le bus D-Bus que `session-headless.sh` crée : c'est la condition pour que les
moteurs GTK/Qt fonctionnent. `noto-basic` couvre déjà le cyrillique ; aucune police supplémentaire n'est
requise pour lui.

**Conséquences.** Les polices Noto ajoutent environ 2 Gio sur disque ; le rendu CJK est **logiciel**
(`pixman`, ADR-0009), sans incidence sur la lisibilité. Le thème évolue en un point (le *drop-in* et les
listes de polices des clients). Le poste de production fixera la locale par défaut et le moteur IME par
utilisateur ; cet ADR ne fige que le socle.

---

## ADR-0014 — Première application Qt/QML : console de télémétrie `mirai-dash`

- **Date** : 13 décembre 2026
- **Statut** : accepté

**Contexte.** La Phase 4 prévoit un shell en Qt/QML. Avant de s'engager sur l'ensemble du shell, il
faut valider tôt la chaîne Qt6 dans la VM : empaquetage des modules Qt, rendu QML sous le backend
**logiciel** (pixman, ADR-0009), intégration à la session Sway et à la méthode de saisie (ADR-0013).
Il faut aussi une surface unique pour la télémétrie, aujourd'hui répartie dans la barre d'état.

**Décision.** Construire `mirai-dash`, une **console de télémétrie** — première application Qt6 /
Qt Quick du projet :

- **Pile** : Qt6 `Quick` uniquement ; le front-end (`Main.qml`) est compilé en ressource par
  `qt_add_qml_module` dans le module `MiraiDash` et chargé par `loadFromModule()`.
- **Données** : un pont C++ (`Telemetry`) exécute le **même `status.sh` que la barre d'état** et en
  lit le JSON — une seule source de vérité pour les deux surfaces, aucune sonde FreeBSD dupliquée.
- **Saisie** : l'application expose les mêmes actions fcitx5 que le module IME de la barre
  (clic gauche : basculer ; clic droit : moteur suivant).
- **Compilation et déploiement** : le binaire est aarch64/FreeBSD, il est donc **compilé dans la
  VM** (cmake + ninja) par [`build.sh`](desktop/widgets/mirai-dash/build.sh), poussé par
  `mirai-dev.sh dash` (et par `gui`). Raccourci de session : `Mod4+Maj+d`.
- **Thème** : palette et typographie du projet (Wired × NERV, ADR-0012).

**Justification.** Valider Qt/QML dès maintenant élimine le principal risque de l'élément « shell
Qt/QML » (modules manquants, rendu incompatible). Réutiliser `status.sh` évite de maintenir deux fois
les mêmes sondes et garantit que la fenêtre et la barre restent cohérentes. Compiler dans la VM est
imposé par l'architecture cible (binaire aarch64), comme pour `mirai-wallpaper` (ADR-0011).

**Conséquences.** La VM de développement dépend désormais des paquets Qt6 (`qt6-base`,
`qt6-declarative`, `qt6-tools`). Le rendu étant logiciel, l'application doit rester sobre (peu
d'animations). Ce premier binaire C++/Qt fixe les conventions (structure `desktop/widgets/<nom>/`,
`build.sh` in-VM, module QML) que reprendront les applications suivantes.

---

## Différés (à traiter dans une phase ultérieure)

- ~~**ADR à venir — Compositor Wayland.**~~ **Clos par l'ADR-0009 : Sway retenu.**
- **ADR à venir — Comportement en cas de non-respect du budget mémoire** (cible VM 8-12 Go).
- **ADR à venir — Politique de divulgation des vulnérabilités** (phase 7).
