# MIRAI — Ordonnanceur (scheduler) (Phase 1)

Étude demandée par la Phase 1 : recenser l'ordonnanceur **effectivement compilé** dans le
noyau `MIRAI`, ses options associées et leur empreinte, afin de déterminer s'il existe un
levier **soustractif** justifiable pour la cible. Étude **non destructive** : seuls des
relevés ont été faits, sur un boot réel en VM.

## 1. Principe directeur

`documentation/architecture/ARCHITECTURE.md` (§3) fixe la règle : **soustractif avant
additif**, et `kernel/config/README.md` (règle 5) protège explicitement l'ordonnanceur :

> « Ne jamais casser le boot. ZFS, réseau, mécanisme de récupération et **scheduler** sont
> intouchables sans validation par un boot réel en VM. »

L'étude part donc du principe qu'un retrait n'est envisagé **que** s'il est mesuré et
réversible, et qu'aucune régression d'interactivité ou de latence n'est acceptable pour la
cible de développement.

## 2. Méthode de relevé (reproductible)

Sur la VM démarrée sous `MIRAI` (aarch64, QEMU/HVF) :

```sh
dev=infrastructure/virtualization/qemu/mirai-dev.sh
"$dev" run 'sysctl -n kern.conftxt | grep -iE "sch|preempt"'   # options effectives
"$dev" run 'sysctl kern.sched'                                  # ordonnanceur + tunables ULE
"$dev" run 'sysctl kern.hz kern.clockrate'                      # cadence horloge
"$dev" run 'grep -nE "SCHED|PREEMPTION|SMP" /usr/src/sys/arm64/conf/std.arm64'
"$dev" run 'grep -nE "sched_ule|sched_4bsd|kern_switch" /usr/src/sys/conf/files'
```

## 3. Relevé mesuré

Relevé du 2026-12-12, boot réel sous `MIRAI`, `kern.bootfile=/boot/kernel.MIRAI/kernel` :

| Grandeur | Valeur mesurée |
| --- | --- |
| Ordonnanceur compilé | **ULE** — `options SCHED_ULE` (`std.arm64:7`, hérité de `GENERIC`) |
| Préemption noyau | **activée** — `options PREEMPTION` (`std.arm64:9`), `kern.sched.preemption=1` |
| SMP | **activé** — `options SMP` (`std.arm64:95`), `kern.smp.disabled=0` |
| Ordonnanceurs disponibles | `kern.sched.available = ULE` (**seul**) ; `kern.sched.name = ULE` |
| Topologie | 6 vCPU dans **un seul** groupe de cache L3 (`mask 3f`) |
| Horloge | `kern.hz=100`, `stathz=127`, `profhz=8127` |
| Objet ordonnanceur | `sched_ule.o` = **272 448 o** ; `kern_switch.o` = **94 856 o** ; `sched_4bsd.o` **absent** |

Tunables ULE relevés (réglables à l'exécution, sans effet sur l'empreinte noyau) :

| Tunable | Valeur | Rôle |
| --- | --- | --- |
| `kern.sched.ule.quantum` | 94488 | quantum de temps (µs) |
| `kern.sched.ule.slice` | 12 | tranches `stathz` par thread interactif |
| `kern.sched.ule.interact` | 30 | seuil de détection interactif/`batch` |
| `kern.sched.ule.preempt_thresh` | 40 | seuil de priorité pour la préemption / IPI |
| `kern.sched.ule.static_boost` | 115 | priorité plancher des threads noyau |
| `kern.sched.ule.affinity` / `balance` | 1 / 1 | affinité et équilibrage multi-cœur actifs |

## 4. Options liées **absentes** de la config effective (et pourquoi)

| Option | État | Raison |
| --- | --- | --- |
| `SCHED_4BSD` | **absent** | ordonnanceur historique, sans topologie ; ULE seul compilé (`sched_4bsd.o` non bâti, `kern.sched.available=ULE`). Aucun retrait à faire : il n'est pas là. |
| `FULL_PREEMPTION` | **absent** | `sys/conf/NOTES` : « for development… DON'T TURN THIS ON » (réduit les performances, multiplie les paniques par conception). Instrumentation de débogage, réservée à `MIRAI_DEBUG`. |
| `SCHED_STATS` | **absent** | instrumentation (compteurs `kern.sched.stats`), réservée au diagnostic. |
| `IPI_PREEMPTION` | **absent** | n'apparaît pas dans `kern.conftxt`. |
| `WITNESS`, `INVARIANTS` | **absents** | débogueurs de verrous ; hors `GENERIC`. |
| `LOCK_PROFILING`, `SLEEPQUEUE_PROFILING`, `TURNSTILE_PROFILING`, `UMTX_PROFILING`, `CALLOUT_PROFILING` | **absents** | profilage de verrous/ordonnancement, hors `GENERIC`. |

Conclusion de ce tableau : la configuration est déjà **celle de production** — aucune option
d'instrumentation ou de débogage d'ordonnancement n'est compilée dans `MIRAI`.

## 5. Éléments déjà retirés touchant l'ordonnancement

Deux passes soustractives antérieures ont déjà allégé la partie ordonnancement/verrous :

- **Passe 33** — `nooptions NUMA` (`std.arm64:8`) : la cible est mono-domaine
  (`vm.ndomains=1`), le code NUMA était inerte. Cf. `kernel/config/README.md`.
- **Passe 43** — `nooptions _KPOSIX_PRIORITY_SCHEDULING` (`std.arm64:55`) : extensions
  temps-réel POSIX P1003.1B orphelines ; les appels `sched_*` restent présents en repli et
  renvoient `ENOSYS`. Le planificateur de threads de base (`sched_ule.c`, `kern_switch.c`)
  est **intact**.

## 6. Levier restant et empreinte

Le **seul** levier soustractif encore identifié côté ordonnancement est `nooptions PREEMPTION`.

- **Site d'usage** : `PREEMPTION` n'intervient que dans **3 fichiers compilés** —
  `sched_ule.c` (choix du `preempt_thresh` par défaut), `kern_switch.c`
  (`kern.sched.preemption`, compteurs de changement de contexte) et `vfs_bio.c`
  (attente des buffers au `bufshutdown`, branche `#ifdef`/`#else`). Le code conditionnel
  est marginal.
- **Empreinte** : gain **estimé faible** (ordre du Ko à quelques Ko) — non mesuré : il
  exigerait un build et un boot dédiés, volontairement non réalisés ici (étude non
  destructive).
- **Contrepartie** : retirer `PREEMPTION` **désactive la préemption des threads en noyau**
  (`kern.sched.preemption=0`) — dégradation de l'interactivité et latence accrue de
  traitement des interruptions (`sys/conf/NOTES` : « helps with interactivity and allows
  interrupt threads to run sooner »). À rebours de la cible (poste de développement,
  réponse interactive), et contraire à l'esprit de la règle 5.

Convertir l'ordonnanceur (basculer vers `SCHED_4BSD`) ou en ajouter un second relèverait de
l'**additif** : hors principe, et sans bénéfice pour la cible.

## 7. Recommandation

1. **Conserver `SCHED_ULE` + `PREEMPTION` en l'état.** La configuration est déjà minimale et
   idiomatique (4BSD, `FULL_PREEMPTION`, `SCHED_STATS` et les profilers de verrous absents) :
   **aucune passe soustractive n'est justifiée** sur l'ordonnanceur.
2. **Traiter l'ordonnancement comme un réglage d'exécution**, pas de build : les tunables
   ULE (`quantum`, `slice`, `interact`, `preempt_thresh`…) se règlent par `loader.conf` /
   `sysctl` sans toucher à l'empreinte du noyau, si un besoin précis apparaît.
3. **Documenter (fait ici)** et ne rien changer : le principal levier restant (`PREEMPTION`)
   détruirait une propriété recherchée pour un gain de taille négligeable.

## 8. Limites

- L'empreinte de `PREEMPTION` est **estimée** par ses sites d'usage (`#ifdef`), non mesurée
  par un build dédié.
- Le relevé porte sur la **cible QEMU actuelle** (6 vCPU, un seul groupe L3) ; une cible
  multi-NUMA ou à topologie plus riche n'appellerait probablement aucune modification de
  build, les tunables ULE étant ajustables à l'exécution.
- Les options de profilage absentes (`WITNESS`, `LOCK_PROFILING`…) ne sont pas des leviers
  de retrait mais des **non-ajouts** : elles n'ont jamais été compilées.
