# Phase 0 — Mise en place du socle de développement (runbook)

Cette procédure produit la VM de développement MIRAI de référence :
FreeBSD 15.1-RELEASE, aarch64, UEFI, racine ZFS, accélérée par HVF.

Deux voies sont possibles :

- **Voie automatisée (recommandée)** — `mirai-vm.sh autoinstall` enchaîne la
  construction d'une ISO d'installation remasterisée, l'installation sans
  écran, le démarrage, le provisioning (compte admin, `sshd`, toolchains,
  environnement de boot) et le snapshot `clean-baseline`.
- **Voie manuelle** — installation interactive via la console VNC, utile pour
  comprendre ou dépanner chaque étape.

## 0. Préparation (hôte macOS)

```sh
brew install qemu xorriso
cd ~/Desktop/MIRAI

./infrastructure/virtualization/qemu/mirai-vm.sh fetch   # télécharge + vérifie SHA256
```

## 1. Voie automatisée

```sh
./infrastructure/virtualization/qemu/mirai-vm.sh autoinstall
```

Déroulé des phases :

1. **keygen** — génère la paire de clés SSH de développement (`~/.mirai/ssh`).
2. **iso** — remasterise l'ISO disc1 :
   - injecte `/etc/installerconfig` (partitionnement ZFS non-interactif,
     `pkgbase` installé depuis le dépôt hors-ligne embarqué sur le média) ;
   - remplace `/boot/loader.conf` (démarrage rapide, mono-console) ;
   - neutralise l'invite « Console type » de `startbsdinstall` ;
   - reconstruit une ISO amorçable UEFI (El Torito).
3. **installation** sans écran sur console série ; la fin est signalée par le
   marqueur `MIRAI-INSTALL-COMPLETE` dans le journal (`autoinstall.log`).
4. **démarrage + provisioning** : attente de SSH puis exécution de
   `phase0-provision.sh` (`boot.log`).
5. **arrêt propre + snapshot** qcow2 `clean-baseline`.

Artefacts (sous `~/.mirai/vm/aarch64/15.1-RELEASE/`) :

| Fichier | Rôle |
| --- | --- |
| `mirai-15.1-aarch64-autoinstall.iso` | ISO d'installation remasterisée |
| `autoinstall.log` | journal série de la phase d'installation |
| `boot.log` | journal série du démarrage du système installé |
| `root-password.txt` | mot de passe root (généré aléatoirement) |

Après succès, démarrer la VM et s'y connecter :

```sh
./infrastructure/virtualization/qemu/mirai-vm.sh run
ssh -i ~/.mirai/ssh/id_ed25519 -p 2222 mirai@localhost
```

> `autoinstall` **réinitialise** le disque et la NVRAM UEFI de la VM : le socle
> est reconstruit de zéro. Les données de la VM précédente sont perdues.

## 2. Voie manuelle (facultatif)

```sh
./infrastructure/virtualization/qemu/mirai-vm.sh create  # disque 80 G + NVRAM UEFI
./infrastructure/virtualization/qemu/mirai-vm.sh install # démarre l'installateur (ISO attachée)
```

La console s'ouvre via VNC (`vnc://localhost:5900`). Réglages à retenir :

| Écran | Choix |
| --- | --- |
| Keymap / Hostname | laisser par défaut / `mirai-dev` |
| Distribution | `base`, `kernel` ; `ports` utile (pas de `lib32` sur aarch64) |
| Partitionnement | **ZFS** (Auto ZFS), **UEFI** activé, chiffrement non requis pour la VM de dev |
| Réseau | DHCP via `vtnet0` (NAT QEMU) |
| Services | cocher `sshd` |
| Utilisateur | compte à ajouter au groupe `wheel` |
| Mot de passe root | à définir et à conserver |

Puis, dans la VM, appliquer le socle :

```sh
scp -P 2222 ~/Desktop/MIRAI/infrastructure/virtualization/provision/phase0-provision.sh root@localhost:/root/
ssh -p 2222 root@localhost 'sh /root/phase0-provision.sh'
```

Le script est idempotent : il crée le compte `mirai` (groupe `wheel`), active
`sshd`, installe git / CMake / Ninja / Python / Rust / Go / Erlang / Elixir,
configure le cache de compilation (`WITH_CCACHE_BUILD`) et crée l'environnement
de boot `clean-baseline`.

## 3. Sources du kernel et noyau MIRAI (Phase 1)

Avec `COMPONENTS="base src"`, l'arbre des sources `releng/15.1` est **déjà** présent dans
`/usr/src` (installé par `pkgbase`). Sinon :

```sh
git clone --depth 1 -b releng/15.1 https://git.FreeBSD.org/src.git /usr/src
```

Compiler et installer le noyau `MIRAI` **à côté** du `GENERIC` packagé (cf. ADR-0005) :

```sh
scp -P 2222 ~/Desktop/MIRAI/kernel/config/MIRAI root@localhost:/usr/src/sys/arm64/conf/MIRAI
ssh -p 2222 root@localhost 'cd /usr/src && make -j"$(sysctl -n hw.ncpu)" buildkernel KERNCONF=MIRAI'
ssh -p 2222 root@localhost 'cd /usr/src && make installkernel KERNCONF=MIRAI INSTKERNNAME=kernel.MIRAI'
ssh -p 2222 root@localhost 'printf "kernel=\"kernel.MIRAI\"\n" >> /boot/loader.conf && shutdown -r now'
```

Après redémarrage, `uname -i` affiche `MIRAI` et `sysctl -n kern.bootfile` vaut
`/boot/kernel.MIRAI/kernel`. Le `GENERIC` reste bootable comme repli.

## 4. Développer à distance (sans console)

La passerelle `mirai-dev.sh` pilote la VM depuis l'hôte (routines « faraday » et
« delamain », cf. ADR-0006) :

```sh
dev=./infrastructure/virtualization/qemu/mirai-dev.sh
"$dev" status           # noyau, BE, espace, dépôt
"$dev" push             # synchronise ~/Desktop/MIRAI -> /home/mirai/mirai
"$dev" run 'uname -a'   # commande distante
"$dev" shell            # shell distant
"$dev" kernel           # buildkernel dans la VM
```

Le compte `mirai` dispose de `sudo` sans mot de passe pour automatiser cette voie.

## 5. Retour arrière

Deux niveaux sont disponibles :

- **Hôte** : `mirai-vm.sh restore clean-baseline` (snapshot disque complet, VM éteinte).
- **Invité** : `bectl activate clean-baseline` puis reboot (environnement de boot ZFS).

## Dépannage

- **Le firmware retombe dans le Shell UEFI** : la VM ne trouve pas d'option de
  démarrage. `autoinstall` recrée la NVRAM à chaque cycle ; l'installateur
  enregistre l'entrée UEFI (`BSDINSTALL_CONFIGCURRENT=yes`) et pose un
  `startup.nsh` de secours sur l'ESP.
- **`zfsboot` demande un nom de pool** (« zroot is already taken ») : le disque
  contient déjà un pool. `autoinstall` repart d'un disque vierge.
- **« no valid consoles! » au démarrage** : sur arm64 il ne faut **pas**
  définir `console="comconsole"` dans `/boot/loader.conf` (pilote x86
  indisponible). La console par défaut provient du firmware EFI.
- **« HVF n'est pas supporté »** : vérifier une machine hôte Apple Silicon et
  un QEMU Homebrew natif (`/opt/homebrew`).
- **Problème de GIC / plus de 8 vCPU** : passer `MIRAI_GIC=3`.
- **SSH injoignable** : vérifier `sshd_enable=YES` dans `/etc/rc.conf` et l'état
  du service via la console VNC.
- **`installkernel` refuse d'écraser `/boot/kernel`** : le système est `pkgbase`
  (base par paquets). Installer le noyau à côté avec
  `INSTKERNNAME=kernel.MIRAI` (cf. ADR-0005).
