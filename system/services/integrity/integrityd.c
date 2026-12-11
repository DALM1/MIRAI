/*
 * MIRAI — mirai-integrityd : premier service natif
 *
 * Matérialise la frontière de privilège décrite dans ARCHITECTURE §2 et
 * ADR-0008. Rôle : mesurer l'intégrité (SHA-256) de fichiers sous une racine
 * autorisée — brique de base de l'« état de confiance » (ARCHITECTURE §5).
 *
 * Contrat d'échange : Mirai.Protocol (enveloppe binaire versionnée, big-endian,
 * sur socket unix(4) SOCK_SEQPACKET) — cf. ADR-0007.
 *
 *   magic | major | minor | type | flags | length | body
 *     4 o     1 o     1 o    2 o    2 o      4 o     N octets
 *
 *   PING    (0x0001) : corps = chaîne de version du service.
 *   MEASURE (0x0010) : corps = chemin relatif à la racine autorisée ;
 *                      réponse = condensat SHA-256 brut (32 octets), ou corps
 *                      vide en cas d'échec.
 *
 * Identité (ADR-0008) :
 *   - la socket est créée en root et remise à root:<groupe>, mode 0660 : seul
 *     le groupe de services peut s'y connecter ;
 *   - le processus abandonne ensuite ses privilèges (setgroups/setgid/setuid) ;
 *   - il entre en Capsicum : plus d'ouverture de fichier arbitraire ; seul
 *     l'accès via la capacité de répertoire ouverte avant l'entrée est permis.
 */

#include <sys/types.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/un.h>
#include <sys/capsicum.h>

#include <err.h>
#include <errno.h>
#include <fcntl.h>
#include <grp.h>
#include <pwd.h>
#include <sha256.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#define MIRAI_MAGIC "MIRI"
#define MIRAI_MAJOR 1
#define MIRAI_MINOR 0
#define MIRAI_HEADER 14
#define MIRAI_MAX_BODY (1024 * 1024)
#define MIRAI_VERSION "mirai-integrityd 0.1"

#define OP_PING 0x0001
#define OP_MEASURE 0x0010

#define DEFAULT_SOCKET "/var/run/mirai/integrity.sock"
#define DEFAULT_USER "_mirai_integrity"
#define DEFAULT_GROUP "mirai"
#define DEFAULT_ROOT "/boot"

static const char *opt_socket = DEFAULT_SOCKET;
static const char *opt_user = DEFAULT_USER;
static const char *opt_group = DEFAULT_GROUP;
static const char *opt_root = DEFAULT_ROOT;
static const char *opt_pidfile = NULL;
static int opt_foreground = 0;

/* Tampons de session : le corps peut atteindre 1 Mio (MIRAI_MAX_BODY). */
static uint8_t recv_buf[MIRAI_HEADER + MIRAI_MAX_BODY];
static uint8_t send_buf[MIRAI_HEADER + 64];

static void
usage(void)
{
	fprintf(stderr,
	    "usage: %s [-f] [-s socket] [-u user] [-g group] [-r root] [-p pidfile]\n",
	    getprogname());
	exit(1);
}

/* --- Enveloppe Mirai.Protocol --------------------------------------------- */

static uint16_t
be16(const uint8_t *p)
{
	return ((uint16_t)p[0] << 8) | (uint16_t)p[1];
}

static uint32_t
be32(const uint8_t *p)
{
	return ((uint32_t)p[0] << 24) | ((uint32_t)p[1] << 16) |
	    ((uint32_t)p[2] << 8) | (uint32_t)p[3];
}

/*
 * Valide une enveloppe entrante. Retourne 0 et remplit *type/*body/*bodylen,
 * ou -1 si l'enveloppe est invalide — auquel cas elle n'est jamais interprétée.
 */
static int
parse_header(const uint8_t *buf, size_t len, uint16_t *type,
    const uint8_t **body, uint32_t *bodylen)
{
	uint32_t declared;

	if (len < MIRAI_HEADER)
		return (-1);
	if (memcmp(buf, MIRAI_MAGIC, 4) != 0)
		return (-1);
	if (buf[4] != MIRAI_MAJOR)
		return (-1);
	if (be16(buf + 8) != 0)		/* drapeaux réservés : doivent être nuls */
		return (-1);

	declared = be32(buf + 10);
	if (declared != len - MIRAI_HEADER)
		return (-1);
	if (declared > MIRAI_MAX_BODY)
		return (-1);

	*type = be16(buf + 6);
	*body = buf + MIRAI_HEADER;
	*bodylen = declared;
	return (0);
}

static size_t
build_reply(uint16_t type, const uint8_t *body, uint32_t bodylen)
{
	send_buf[0] = 'M';
	send_buf[1] = 'I';
	send_buf[2] = 'R';
	send_buf[3] = 'I';
	send_buf[4] = MIRAI_MAJOR;
	send_buf[5] = MIRAI_MINOR;
	send_buf[6] = (uint8_t)(type >> 8);
	send_buf[7] = (uint8_t)(type & 0xff);
	send_buf[8] = 0;
	send_buf[9] = 0;
	send_buf[10] = (uint8_t)(bodylen >> 24);
	send_buf[11] = (uint8_t)(bodylen >> 16);
	send_buf[12] = (uint8_t)(bodylen >> 8);
	send_buf[13] = (uint8_t)(bodylen);

	if (bodylen > 0)
		memcpy(send_buf + MIRAI_HEADER, body, bodylen);
	return (MIRAI_HEADER + bodylen);
}

/* --- Opération MEASURE ---------------------------------------------------- */

/*
 * Condensat SHA-256 du fichier situé sous la racine autorisée. `rootfd` est une
 * capacité de répertoire : O_RESOLVE_BENEATH interdit toute évasion hors de la
 * racine (« .. », chemin absolu, lien symbolique sortant).
 */
static int
measure(int rootfd, const uint8_t *name, uint32_t namelen, uint8_t *digest)
{
	char rel[256];
	SHA256_CTX ctx;
	uint8_t chunk[65536];
	int fd;
	ssize_t n;

	if (namelen == 0 || namelen >= sizeof(rel))
		return (-1);
	if (memchr(name, '\0', namelen) != NULL)
		return (-1);

	memcpy(rel, name, namelen);
	rel[namelen] = '\0';

	fd = openat(rootfd, rel, O_RDONLY | O_CLOEXEC | O_RESOLVE_BENEATH);
	if (fd < 0)
		return (-1);

	SHA256_Init(&ctx);
	while ((n = read(fd, chunk, sizeof(chunk))) > 0)
		SHA256_Update(&ctx, chunk, (size_t)n);
	if (n < 0) {
		close(fd);
		return (-1);
	}
	close(fd);

	SHA256_Final(digest, &ctx);
	return (0);
}

/* --- Session -------------------------------------------------------------- */

static void
serve(int cfd, int rootfd)
{
	uint16_t type;
	const uint8_t *body;
	uint32_t bodylen;
	ssize_t n;
	size_t reply;

	for (;;) {
		n = recv(cfd, recv_buf, sizeof(recv_buf), 0);
		if (n <= 0)
			return;			/* fin de session ou erreur */
		if (parse_header(recv_buf, (size_t)n, &type, &body, &bodylen) != 0)
			continue;		/* enveloppe invalide : ignorée */

		switch (type) {
		case OP_PING:
			reply = build_reply(type, (const uint8_t *)MIRAI_VERSION,
			    (uint32_t)strlen(MIRAI_VERSION));
			(void)send(cfd, send_buf, reply, 0);
			break;

		case OP_MEASURE: {
			uint8_t digest[32];

			if (measure(rootfd, body, bodylen, digest) == 0)
				reply = build_reply(type, digest, sizeof(digest));
			else
				reply = build_reply(type, NULL, 0);
			(void)send(cfd, send_buf, reply, 0);
			break;
		}

		default:
			/* Opération inconnue : ignorée, sans interprétation. */
			break;
		}
	}
}

/* --- Mise en place -------------------------------------------------------- */

static void
drop_privileges(gid_t gid, uid_t uid)
{
	if (setgroups(1, &gid) != 0)
		err(1, "setgroups");
	if (setgid(gid) != 0)
		err(1, "setgid");
	if (setuid(uid) != 0)
		err(1, "setuid");
	if (setuid(0) == 0)
		errx(1, "privilèges root non abandonnés");
}

int
main(int argc, char *argv[])
{
	struct sockaddr_un sun;
	struct group *gr;
	struct passwd *pw;
	cap_rights_t rights;
	gid_t gid;
	uid_t uid;
	int ch, listenfd, rootfd, cfd;

	while ((ch = getopt(argc, argv, "fs:u:g:r:p:")) != -1) {
		switch (ch) {
		case 'f':
			opt_foreground = 1;
			break;
		case 's':
			opt_socket = optarg;
			break;
		case 'u':
			opt_user = optarg;
			break;
		case 'g':
			opt_group = optarg;
			break;
		case 'r':
			opt_root = optarg;
			break;
		case 'p':
			opt_pidfile = optarg;
			break;
		default:
			usage();
		}
	}

	if ((gr = getgrnam(opt_group)) == NULL)
		errx(1, "groupe inconnu : %s", opt_group);
	if ((pw = getpwnam(opt_user)) == NULL)
		errx(1, "utilisateur inconnu : %s", opt_user);
	gid = gr->gr_gid;
	uid = pw->pw_uid;

	(void)signal(SIGPIPE, SIG_IGN);

	/* Socket : créée en root, remise à root:<groupe>, mode 0660. */
	if ((listenfd = socket(AF_UNIX, SOCK_SEQPACKET, 0)) < 0)
		err(1, "socket");

	memset(&sun, 0, sizeof(sun));
	sun.sun_family = AF_UNIX;
	if (strlcpy(sun.sun_path, opt_socket, sizeof(sun.sun_path)) >=
	    sizeof(sun.sun_path))
		errx(1, "chemin de socket trop long : %s", opt_socket);

	(void)unlink(opt_socket);
	if (bind(listenfd, (struct sockaddr *)&sun, sizeof(sun)) != 0)
		err(1, "bind %s", opt_socket);
	if (chown(opt_socket, 0, gid) != 0)
		err(1, "chown %s", opt_socket);
	if (chmod(opt_socket, 0660) != 0)
		err(1, "chmod %s", opt_socket);
	if (listen(listenfd, 8) != 0)
		err(1, "listen");

	if (!opt_foreground && daemon(0, 0) != 0)
		err(1, "daemon");

	if (opt_pidfile != NULL) {
		FILE *f = fopen(opt_pidfile, "w");

		if (f != NULL) {
			(void)fprintf(f, "%ld\n", (long)getpid());
			(void)fclose(f);
		}
	}

	/* Capacité de répertoire, ouverte AVANT l'abandon des privilèges. */
	if ((rootfd = open(opt_root, O_RDONLY | O_DIRECTORY | O_CLOEXEC)) < 0)
		err(1, "open %s", opt_root);

	drop_privileges(gid, uid);

	/* Capsicum : plus d'ouverture arbitraire, la capacité seule reste utile. */
	cap_rights_init(&rights, CAP_LOOKUP);
	if (cap_rights_limit(rootfd, &rights) != 0)
		err(1, "cap_rights_limit");
	if (cap_enter() != 0)
		err(1, "cap_enter");

	for (;;) {
		cfd = accept(listenfd, NULL, NULL);
		if (cfd < 0) {
			if (errno == EINTR)
				continue;
			break;
		}
		serve(cfd, rootfd);
		(void)close(cfd);
	}

	return (0);
}
