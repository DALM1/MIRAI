# MIRAI — Réseau (Phase 1)

Étude demandée par la Phase 1 : recenser la pile réseau **effectivement compilée** dans le
noyau `MIRAI`, ses options, ses pilotes et son empreinte, afin de déterminer s'il subsiste
un levier **soustractif** justifiable pour la cible. Troisième et dernier sous-domaine de
l'item « Étudier scheduler, gestion mémoire, réseau » (après `scheduler.md` et
`memory.md`). Étude **non destructive** : seuls des relevés ont été faits, sur un boot réel
en VM. Le seul levier soustractif candidat identifié (§6) a été **évalué puis écarté** : la
tentative de retrait est consignée en §8.

## 1. Principe directeur

`documentation/architecture/ARCHITECTURE.md` (§3) fixe la règle : **soustractif avant
additif**. `kernel/config/README.md` (règle 5) place le réseau parmi les éléments
protégés :

> « Ne jamais casser le boot. ZFS, réseau, mécanisme de récupération et scheduler sont
> intouchables sans validation par un boot réel en VM. »

La cible de développement est une machine QEMU `virt` (aarch64, HVF) dont le réseau se
réduit à **`vtnet0`** (virtio-net, NAT utilisateur `10.0.2.0/24`) et **`lo0`**. Toute
réduction de la pile doit donc être jugée à l'aune de ce seul usage — mais validée par un
boot réel, l'accès même à la VM passant par `vtnet0` (SSH).

## 2. Méthode de relevé (reproductible)

Sur la VM démarrée sous `MIRAI` (aarch64, QEMU/HVF) :

```sh
dev=infrastructure/virtualization/qemu/mirai-dev.sh
"$dev" run 'sysctl -n kern.conftxt | grep -iE "inet|tcp|udp|vlan|bridge|lagg|pf|ipfw|netmap|bpf|netgraph|sctp"'
"$dev" run 'ifconfig -a'                                 # interfaces instanciées
"$dev" run 'sysctl -a net 2>/dev/null | wc -l'           # surface sysctl réseau
"$dev" run 'sysctl net.inet.tcp.cc.algorithm net.inet.tcp.cc.available'
"$dev" run 'netstat -i'                                  # compteurs par interface
"$dev" run 'kldstat'                                     # modules réseau chargés
```

Source côté sources (`/usr/src/sys`) :

```sh
grep -rn NETLINK conf/options arm64/conf/DEFAULTS   # ce qui déclare les options réseau
```

## 3. Relevé mesuré

Relevé du 2026-12-12, boot réel sous `MIRAI`, `kern.bootfile=/boot/kernel.MIRAI/kernel` :

| Grandeur | Valeur mesurée |
| --- | --- |
| Noyau statique `MIRAI` | **7 815 232 o** (31 `device`, famille réseau incluse) |
| Interfaces instanciées | **`vtnet0`** (10.0.2.15/24, MTU 1500) + **`lo0`** (MTU 16384) — rien d'autre |
| Protocoles compilés | **`INET` uniquement** (IPv4). Pas d'`INET6` (`available` vide), pas de `SCTP`, pas d'IPsec |
| Contrôle de congestion | CUBIC seul (`net.inet.tcp.cc.algorithm=cubic`, `available` = `cubic`) |
| Surface sysctl réseau | **278** entrées `net.*` |
| Files ISR | `net.isr.numthreads=1`, `maxthreads=1`, `dispatch=direct` |
| Tampons | `kern.ipc.maxsockbuf=8 388 608` (8 Mio), `kern.ipc.nmbclusters=511 739`, TCP `sendbuf_max`/`recvbuf_max=8 388 608` |
| Modules réseau chargés | **aucun** (`vtnet` est statique ; `if_vtnet.ko` présent mais inutilisé) |

Options réseau restantes dans `kern.conftxt` (sur les 33 `options` effectives) :

| Option | Origine | Rôle |
| --- | --- | --- |
| `INET` | `std.arm64` | Pile IPv4 (TCP/UDP/ICMP/IGMP/raw) — cœur non optionnel du réseau de la cible |
| `NETLINK` | `arm64/conf/DEFAULTS:20` | Famille de sockets `netlink(4)` (communication noyau↔utilisateur) |
| `CC_CUBIC` | `arm64/conf/DEFAULTS:16`, `std.arm64:14` | Algorithme de contrôle de congestion CUBIC (défaut) |

`device` réseau retenus : `ether` (socle `if_ethersubr`), `loop`, `bpf`, `virtio`,
`virtio_pci`, `virtio_blk`, `vtnet`, `crypto` (opencrypto, partagé avec ZFS). Aucun
pilote réseau physique, aucune interface virtuelle logicielle (`bridge`, `lagg`, `vlan`,
`gif`, `tuntap`), aucun `netmap`.

## 4. Inventaire de la pile effective

Le réseau de la cible se limite à la **chaîne IPv4 sur virtio-net** :

- **Couche lien** — `ether`/`if_ethersubr` (trames Ethernet), `if_vtnet` (virtio-net-pci),
  `bpf` (Berkeley Packet Filter : requis par `dhclient`/`tcpdump`).
- **Couche réseau** — `INET` (`netinet` : `ip_input`/`ip_output`, `udp_usrreq`,
  `tcp_*`), ICMP, IGMP, raw.
- **Transport** — TCP (avec CUBIC) et UDP ; fast-path `net.isr` en mode `direct`.
- **Interface locale** — `loop`/`lo0` (boucle interne 127.0.0.1).

Ce qui a **déjà disparu** : IPv6 (`INET6`, passe 50), SCTP / TCP Fast Open / TCP
Blackbox / IPsec (`options-villes`, passe 14), kTLS (passe 22), vidage réseau
`netdump`/`debugnet` (passe 20), routage multipath/FIB modulaire (passe 41), les
interfaces logicielles `vlan`/`gif`/`tuntap` (passes 12 et 44), le framework `iflib`
(passe 29), `netmap` (passe 7), les 19 NIC non-virtio (passe 5).

## 5. Éléments déjà retirés touchant le réseau

| Passe | Élément | Effet mesuré |
| --- | --- | --- |
| 3–4 | `em`, `axa` (NIC Intel / Adaptec) | −448 416 o |
| 5 | 19 pilotes NIC filaire non-virtio | −1 733 240 o |
| 7 | `mii`/`miibus`/`mdio`, `netmap`, `pci_n1sdp` | inclus dans −1 015 448 o |
| 12 | Tunnels logiques `gif`, `tuntap` | −83 800 o |
| 14 | `SCTP_SUPPORT`, `TCP_OFFLOAD`, `TCP_RFC7413`, `TCP_BLACKBOX`, `IPSEC_SUPPORT`, `IPSEC_OFFLOAD`, `IEEE80211_*` | −218 296 o |
| 17 | `VIMAGE` (virtualisation de pile réseau) | −207 408 o |
| 20 | `DEBUGNET`, `NETDUMP` | −80 504 o |
| 22 | `KERN_TLS` (kTLS) | −105 736 o |
| 29 | Framework `iflib` orphelin | −27 368 o |
| 32 | `TCP_HHOOK` (hhook(9)) | −160 o |
| 38 | `RATELIMIT` (limitation de débit TX, héritée Azure) | −13 000 o |
| 41 | `ROUTE_MPATH`, `FIB_ALGO` | −17 800 o |
| 44 | `device vlan` (802.1Q) | −68 272 o |
| 50 | `INET6` (pile IPv6) | −381 528 o |

Constat : la pile réseau a été l'objet de **14 passes soustractives**, soit l'essentiel de
ce qui était retirable a déjà été retiré. Le détail figure dans `kernel/config/README.md`.

## 6. Leviers restants et empreinte

Après ces passes, il ne reste **qu'un** candidat soustractif crédible, plus des réglages :

- **`NETLINK`** (déclaré par `arm64/conf/DEFAULTS:20`) — la famille de sockets
  `netlink(4)`. Elle **n'est pas nécessaire au boot** ni à aucun composant requis par la
  cible (SSH, DHCP, ZFS, ntpd fonctionnent sur les sockets de routage/`AF_INET`
  classiques) : c'est donc le **seul** candidat soustractif théorique. Cependant il **n'est
  pas retirable proprement** : `netlink_glue.c` et `netlink_message_parser.c` sont marqués
  `standard` dans `conf/files` (toujours compilés) et le bloc `#ifndef NETLINK` de
  `netlink_glue.c` appelle `get_stub_writer`, **symbole défini nulle part** dans l'arbre.
  `nooptions NETLINK` **casse donc la compilation** — la tentative est consignée en §8.
- **`CC_CUBIC`** — **non retenu** : c'est l'algorithme de congestion **par défaut** de la
  pile ; le retirer (retour à NewReno) dégraderait le comportement réseau de production.
  Ce n'est pas un gain de surface mais un **changement de politique**, hors principe
  soustractif.
- **`device bpf`** — **conservé** : consommé par `dhclient` (bail DHCP de `vtnet0`) et par
  tout diagnostic réseau (`tcpdump`). Le retirer casserait l'obtention d'adresse.
- **Réglages (hors noyau / non soustractifs)** : `net.isr.numthreads=1` (6 vCPU
  disponibles ; montée en charge possible), `kern.ipc.maxsockbuf` (8 Mio). Ce sont des
  **tunables** modifiables à chaud, sans effet sur la taille du binaire.

## 7. Recommandation

1. **Ne rien retirer** : la pile réseau a déjà fait l'objet de 14 passes et le seul
   candidat restant (`NETLINK`) n'est **pas retirable proprement** (§6, §8). Il n'existe
   donc **aucun levier soustractif** à ce stade.
2. **Ne pas toucher** `INET`, `CC_CUBIC`, `device bpf`, `device ether`, `vtnet` : ce sont
   des éléments de production directement exercés par la cible.
3. **Traiter les réglages (`net.isr.*`, `kern.ipc.*`) comme des tunables de politique**,
   pas comme des passes soustractives : ils n'affectent pas la taille livrée.

## 8. Tentative de retrait de `NETLINK` — non retenue (build cassé)

Le seul levier candidat (§6) a été **tenté puis abandonné** après échec de compilation :

1. Environnement de repli créé (`bectl create avant-soustraction-netlink`) et état mesuré
   (`mirai-dev.sh measure avant-netlink`) : **7 815 232 o**, ident `MIRAI`, `bootfile`
   `/boot/kernel.MIRAI/kernel`.
2. `nooptions NETLINK` ajouté à `KERNECONF MIRAI`, config installée, `buildkernel`
   relancé avec `MODULES_OVERRIDE` (préservation de l'ensemble de 30 modules).
3. **Échec** :

   ```
   /usr/src/sys/netlink/netlink_glue.c:116:10: error: call to undeclared function
     'get_stub_writer'; ISO C99 ... [-Werror,-Wimplicit-function-declaration]
   *** [netlink_glue.o] Error code 1
   ```

4. **Cause** : `netlink_glue.c` et `netlink_message_parser.c` sont déclarés
   `standard` (`conf/files:4536-4537`) et donc **toujours compilés** ; le bloc
   `#ifndef NETLINK` de `netlink_glue.c` (l.107+) fournit les *stubs* de la variante
   modulaire et référence `get_stub_writer`, **introuvable dans tout l'arbre**
   (`grep -rn get_stub_writer sys/` ne renvoie que les deux appelants). Le chemin
   `nooptions NETLINK` (et, sans doute, le build modulaire de `netlink`) est donc **cassé
   en amont** dans cette révision de `releng/15.1` — ce n'est pas un levier configurable.

Aucune installation n'a été faite : le noyau de la VM **reste celui de la passe 56**
(7 815 232 o, inchangé), donc **aucun repli n'est nécessaire**. Le boot environment de
repli a été supprimé et `nooptions NETLINK` retiré de `KERNECONF MIRAI`.

**Conclusion.** `NETLINK` est conservé : il ne peut pas être retiré au niveau de la
configuration sans corriger la source (`conf/files` / `netlink_glue.c`), ce qui sortirait
du principe soustractif « config d'abord » et introduirait un écart de source non
justifié. La pile réseau de `MIRAI` est donc **déjà au plus près de son strict minimum**.

## 9. Limites

- Le relevé porte sur la **cible QEMU actuelle** ; une cible matérielle réelle
  réintroduirait des pilotes NIC et, éventuellement, IPv6/IPsec (voir `ROADMAP.md`).
- La surface `net.*` (278 `sysctl`) reflète la config compilée, pas un coût de retrait.
- `NETLINK` étant une famille de sockets, son retrait est sans effet sur le réseau de la
  cible **actuelle** ; un outil userland tiers (port) qui l'utiliserait cesserait de
  fonctionner — ce qui est sans objet sur la cible nue.
