# MIRAI — Diagnostic kernel (Phase 1)

Ce document fixe une voie de travail simple pour diagnostiquer un noyau `MIRAI`
sans polluer le noyau de production.

## Objectif

- garder `MIRAI` comme noyau stable ;
- réserver l'instrumentation lourde à `MIRAI_DEBUG` ;
- pouvoir collecter rapidement l'état du système depuis l'hôte ;
- conserver un chemin de retour immédiat (`GENERIC`, `MIRAI`, boot environment).

## Configurations

| KERNCONF | Usage |
| --- | --- |
| `MIRAI` | noyau courant de développement, proche de `GENERIC` |
| `MIRAI_DEBUG` | noyau de diagnostic, avec le débogueur interactif `DDB` |

`MIRAI_DEBUG` est défini dans `kernel/config/MIRAI_DEBUG` et hérite de `MIRAI`.
`MIRAI` hérite de `GENERIC`, qui fournit déjà `KDB`, `KDB_TRACE`, `KDTRACE_HOOKS`,
`KDTRACE_FRAME`, `DDB_CTF` et `INCLUDE_CONFIG_FILE` (via `std.arm64`). Le seul ajout
propre à `MIRAI_DEBUG` est `DDB`, absent de `GENERIC` : sans lui, `debug.kdb.available`
reste vide (KDB n'a aucun backend).

## Préparer la VM

Le provisioning active maintenant la collecte des crash dumps :

```sh
dumpdev="AUTO"
savecore_enable="YES"
```

Les dumps sont stockés dans `/var/crash`.

Avant de tester un noyau de debug :

```sh
bectl list
bectl create avant-debug-$(date +%Y%m%d-%H%M%S)
```

## Compiler depuis l'hôte

`mirai-dev.sh push` ne synchronise que le dépôt (vers `/home/mirai/mirai`), pas l'arbre
source `/usr/src` de la VM : les `KERNCONF` du dépôt doivent y être copiés avant le build.

```sh
dev=infrastructure/virtualization/qemu/mirai-dev.sh
"$dev" push
# rendre les KERNCONF du dépôt visibles par config(8) dans la VM :
"$dev" run 'sudo cp -f /home/mirai/mirai/kernel/config/MIRAI \
  /home/mirai/mirai/kernel/config/MIRAI_DEBUG /usr/src/sys/arm64/conf/'
"$dev" kernel-debug
```

Installation dans la VM :

```sh
cd /usr/src
make installkernel TARGET=arm64 TARGET_ARCH=aarch64 \
  KERNCONF=MIRAI_DEBUG INSTKERNNAME=kernel.MIRAI_DEBUG
sysrc -f /boot/loader.conf kernel=kernel.MIRAI_DEBUG
reboot
```

Retour au noyau stable :

```sh
sysrc -f /boot/loader.conf kernel=kernel.MIRAI
reboot
```

Retour au noyau packagé de secours :

```sh
sysrc -f /boot/loader.conf kernel=kernel
reboot
```

## Collecte rapide

Depuis l'hôte :

```sh
dev=infrastructure/virtualization/qemu/mirai-dev.sh
"$dev" diag
```

Cette commande collecte :

- identité du noyau (`uname`, `kern.bootfile`) ;
- boot environments disponibles ;
- configuration compilée (`kern.conftxt` si exposée) ;
- disponibilité KDB/DTrace ;
- modules chargés ;
- état mémoire et interruptions (`vmstat`) ;
- activité disque (`iostat`) ;
- fin du journal noyau (`dmesg`) ;
- configuration et contenu de `/var/crash`.

## Boucle de diagnostic minimale

1. Reproduire sur `MIRAI` si possible.
2. Basculer sur `MIRAI_DEBUG` seulement si l'instrumentation est nécessaire.
3. Capturer `mirai-dev.sh diag` avant toute autre manipulation.
4. Reproduire le problème.
5. Récupérer `dmesg`, `/var/crash`, et comparer avec l'instantané initial.
6. Revenir à `MIRAI` dès que la session de diagnostic est terminée.

## Commandes utiles dans la VM

```sh
uname -i
sysctl kern.bootfile
sysctl debug.kdb.available
sysctl debug.kdb.current
dtrace -l | head
vmstat -s
vmstat -i
vmstat -m | head
kgdb /usr/lib/debug/boot/kernel.MIRAI_DEBUG/kernel.debug /var/crash/vmcore.N
```

## Validation du noyau de debug

Effectuée en VM (aarch64, 6 vCPU / 8 Gio, HVF) sur un boot réel de `MIRAI_DEBUG` :

- `uname -i` → `MIRAI_DEBUG`, `kern.bootfile` → `/boot/kernel.MIRAI_DEBUG/kernel` ;
- `debug.kdb.available` → `ddb` (sur `MIRAI`, ce même `sysctl` est vide : confirmation
  que `DDB` est le seul apport réel de `MIRAI_DEBUG`) ;
- `dtrace -l` → 67 383 sondes (providers `dtrace`, `fbt`, …), après `kldload dtraceall` ;
- `vmstat` opérationnel via `mirai-dev.sh diag`.

Après la session : `kernel="kernel.MIRAI"` dans `/boot/loader.conf`, puis `reboot`.

## Limites actuelles

- `systat` reste utile pour l'exploration interactive dans la VM, mais n'est pas
  embarqué dans `mirai-dev.sh diag` car ce flux doit rester non interactif.
- Aucun patch kernel n'est encore introduit : ce socle sert à sécuriser la première
  passe soustractive et les futures investigations.
