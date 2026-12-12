#!/usr/bin/env python3
# -*- coding: utf-8 -*-
#
# MIRAI — traducteur de paquets FreeBSD (.pkg) vers le format ALPM
#
# Objectif : convertir un paquet natif FreeBSD (archive tar contenant un
# manifeste UCL « +MANIFEST » et l'arborescence des fichiers) en paquet ALPM
# (.pkg.tar.zst) consommable par pacman, avec un « .PKGINFO » valide à la
# racine de l'archive.
#
# Ce n'est PAS un dépôt Arch : les binaires restent des binaires FreeBSD
# (ABI FreeBSD/aarch64) ; seule l'enveloppe du paquet est traduite pour que
# pacman l'installe et le suive dans sa base locale.
#
# Usage :
#   pkg2alpm.py <entree.pkg> <sortie.pkg.tar.zst>
#   pkg2alpm.py <entree.pkg> <dossier/>
#
#   Si la seconde cible est un dossier existant, le nom de sortie est dérivé
#   (<nom>-<version>-aarch64.pkg.tar.zst).
#
# Silencieux en cas de succès ; toute erreur est écrite sur la sortie standard
# d'erreur et se termine par un code non nul. Dépendances : bibliothèque
# standard Python uniquement + /usr/bin/tar (bsdtar) pour l'extraction et la
# recompression zstd.

import os
import shutil
import subprocess
import sys
import tempfile

TAR = "/usr/bin/tar"
ARCH = "aarch64"
# Version de paquet (pkgrel) attribuée aux paquets traduits. Les entrées de la
# base ALPM sont nommées « <nom>-<pkgver>-<pkgrel> » : le second tiret est
# indispensable, car pacman localise la version en remontant deux tirets.
PKGREL = "1"


class ErreurUCL(Exception):
	"""Erreur de syntaxe d'un manifeste UCL."""


# --- Analyseur UCL minimaliste --------------------------------------------
#
# Suffisant pour un manifeste pkg : objets « { ... } », tableaux « [ ... ] »,
# chaînes entre guillemets (avec échappements), jetons nus (nombres, booléens)
# et séparateurs « : », « = » ou simple espace. Le format émis par pkg est en
# pratique un sous-ensemble JSON, que cet analyseur reconnaît sans dépendre du
# module json.

def analyser_ucl(texte):
	pos = [0]
	taille = len(texte)

	def saut_espaces():
		while pos[0] < taille and texte[pos[0]] in " \t\r\n":
			pos[0] += 1

	def chaine():
		# pos[0] pointe sur le guillemet ouvrant.
		pos[0] += 1
		buf = []
		echappements = {"n": "\n", "t": "\t", "r": "\r",
		                "\\": "\\", '"': '"', "/": "/"}
		while pos[0] < taille:
			c = texte[pos[0]]
			if c == "\\":
				pos[0] += 1
				if pos[0] >= taille:
					break
				e = texte[pos[0]]
				buf.append(echappements.get(e, e))
				pos[0] += 1
			elif c == '"':
				pos[0] += 1
				return "".join(buf)
			else:
				buf.append(c)
				pos[0] += 1
		raise ErreurUCL("chaîne non terminée")

	def jeton_nu():
		debut = pos[0]
		while pos[0] < taille and texte[pos[0]] not in " \t\r\n,}]=:":
			pos[0] += 1
		jeton = texte[debut:pos[0]]
		if jeton == "true":
			return True
		if jeton == "false":
			return False
		if jeton == "null":
			return None
		if jeton.isdigit():
			return int(jeton)
		return jeton

	def valeur():
		saut_espaces()
		if pos[0] >= taille:
			raise ErreurUCL("valeur attendue")
		c = texte[pos[0]]
		if c == "{":
			return objet()
		if c == "[":
			return tableau()
		if c == '"':
			return chaine()
		return jeton_nu()

	def cle():
		saut_espaces()
		if texte[pos[0]] == '"':
			nom = chaine()
		else:
			debut = pos[0]
			while pos[0] < taille and texte[pos[0]] not in " \t\r\n:=,}]":
				pos[0] += 1
			nom = texte[debut:pos[0]]
		saut_espaces()
		if pos[0] < taille and texte[pos[0]] in ":=":
			pos[0] += 1
		return nom

	def objet():
		pos[0] += 1  # '{'
		resultat = {}
		while True:
			saut_espaces()
			if pos[0] >= taille:
				raise ErreurUCL("objet non fermé")
			if texte[pos[0]] == "}":
				pos[0] += 1
				return resultat
			if texte[pos[0]] == ",":
				pos[0] += 1
				continue
			nom = cle()
			resultat[nom] = valeur()
			saut_espaces()
			if pos[0] < taille and texte[pos[0]] == ",":
				pos[0] += 1

	def tableau():
		pos[0] += 1  # '['
		resultat = []
		while True:
			saut_espaces()
			if pos[0] >= taille:
				raise ErreurUCL("tableau non fermé")
			if texte[pos[0]] == "]":
				pos[0] += 1
				return resultat
			if texte[pos[0]] == ",":
				pos[0] += 1
				continue
			resultat.append(valeur())
			saut_espaces()
			if pos[0] < taille and texte[pos[0]] == ",":
				pos[0] += 1

	racine = valeur()
	saut_espaces()
	return racine


# --- Conversion ------------------------------------------------------------

def version_alpm(brute):
	# Dans ALPM, le tiret sépare pkgver et pkgrel : le pkgver lui-même ne doit
	# pas en contenir. La virgule (suffixe de version FreeBSD, ex. « 1.10.0_3,1 »)
	# n'est pas un caractère admis non plus. On neutralise les deux.
	return str(brute).replace("-", "_").replace(",", "_")


def version_complete(brute):
	# Version ALPM complète « pkgver-pkgrel » : c'est elle qui figure dans le
	# champ pkgver du .PKGINFO, dans « provides » et dans le nom de fichier.
	return "%s-%s" % (version_alpm(brute), PKGREL)


def nom_alpm(brut):
	# Le nom de paquet ne peut pas contenir d'espace.
	return str(brut).replace(" ", "_")


def taille_installee(manifeste, racine):
	# Taille installée : « flatsize » du manifeste, sinon somme des fichiers.
	flatsize = manifeste.get("flatsize")
	if isinstance(flatsize, int) and flatsize >= 0:
		return flatsize
	total = 0
	for chemin, _dirs, fichiers in os.walk(racine):
		for nom in fichiers:
			try:
				total += os.lstat(os.path.join(chemin, nom)).st_size
			except OSError:
				pass
	return total


def dependances(manifeste):
	# « deps » est une table { nom: { origin, version } } (forme réelle du
	# manifeste pkg). On tolère aussi la forme liste.
	brut = manifeste.get("deps") or {}
	paires = []
	if isinstance(brut, dict):
		for nom, info in brut.items():
			ver = info.get("version") if isinstance(info, dict) else None
			paires.append((nom, ver))
	elif isinstance(brut, list):
		for info in brut:
			if isinstance(info, dict) and "name" in info:
				paires.append((info["name"], info.get("version")))
	return paires


def licences(manifeste):
	brut = manifeste.get("licenses")
	if isinstance(brut, list):
		return [str(x) for x in brut]
	if isinstance(brut, str):
		return [brut]
	return []


def gen_pkginfo(manifeste, taille):
	nom = nom_alpm(manifeste["name"])
	version = version_complete(manifeste["version"])
	lignes = [
		"# généré par MIRAI (pkg2alpm.py) depuis un paquet FreeBSD",
		"pkgname = %s" % nom,
		"pkgbase = %s" % nom,
		"pkgver = %s" % version,
	]
	description = manifeste.get("comment") or manifeste.get("desc") or nom
	lignes.append("pkgdesc = %s" % str(description).splitlines()[0])
	if manifeste.get("www"):
		lignes.append("url = %s" % manifeste["www"])
	lignes.append("size = %d" % taille)
	lignes.append("arch = %s" % ARCH)
	for lic in licences(manifeste):
		lignes.append("license = %s" % lic)
	for nom_dep, ver_dep in dependances(manifeste):
		nom_dep = nom_alpm(nom_dep)
		if ver_dep:
			lignes.append("depend = %s>=%s" % (nom_dep, version_complete(ver_dep)))
		else:
			lignes.append("depend = %s" % nom_dep)
	lignes.append("provides = %s=%s" % (nom, version))
	return "\n".join(lignes) + "\n"


def extraire(pkg, dest):
	# bsdtar (libarchive) détecte seul la compression (zstd) du .pkg. Les
	# membres du .pkg portent un chemin absolu (/usr/local/...) : bsdtar retire
	# le « / » d'en-tête à l'extraction (c'est l'attendu). Le message associé
	# est capturé et n'est réaffiché qu'en cas d'échec.
	subprocess.run([TAR, "-xf", pkg, "-C", dest], check=True,
	               stderr=subprocess.PIPE)


def recomposer(racine, sortie):
	# Archive tar : « .PKGINFO » en tête, puis l'arborescence. Les chemins sont
	# relatifs à la racine (usr/local/...), ce que pacman attend ; compression
	# zstd via --zstd (libarchive).
	entrees = sorted(n for n in os.listdir(racine) if n != ".PKGINFO")
	commande = [TAR, "--zstd", "-cf", sortie, "--", ".PKGINFO"] + entrees
	subprocess.run(commande, cwd=racine, check=True, stderr=subprocess.PIPE)


def convertir(pkg, cible):
	if not os.path.isfile(pkg):
		raise SystemExit("pkg2alpm : paquet introuvable : %s" % pkg)

	travail = tempfile.mkdtemp(prefix="pkg2alpm.")
	try:
		extraire(pkg, travail)

		manifeste = analyser_ucl(open(os.path.join(travail, "+MANIFEST")).read())
		if "name" not in manifeste or "version" not in manifeste:
			raise SystemExit("pkg2alpm : manifeste incomplet (name/version) : %s" % pkg)

		nom = nom_alpm(manifeste["name"])
		version = version_complete(manifeste["version"])

		# On retire les fichiers de métadonnées pkg : seuls .PKGINFO et
		# l'arborescence doivent figurer dans le paquet ALPM.
		for meta in os.listdir(travail):
			if meta.startswith("+"):
				os.remove(os.path.join(travail, meta))

		taille = taille_installee(manifeste, travail)
		with open(os.path.join(travail, ".PKGINFO"), "w") as f:
			f.write(gen_pkginfo(manifeste, taille))

		nom_fichier = "%s-%s-%s.pkg.tar.zst" % (nom, version, ARCH)
		if os.path.isdir(cible):
			sortie = os.path.join(cible, nom_fichier)
		elif cible.endswith("/"):
			os.makedirs(cible, exist_ok=True)
			sortie = os.path.join(cible, nom_fichier)
		else:
			sortie = cible

		recomposer(travail, os.path.abspath(sortie))
		return sortie
	finally:
		shutil.rmtree(travail, ignore_errors=True)


def main(argv):
	if len(argv) != 3:
		sys.stderr.write("usage: pkg2alpm.py <entree.pkg> <sortie.pkg.tar.zst|dossier>\n")
		return 2
	try:
		convertir(argv[1], argv[2])
	except subprocess.CalledProcessError as erreur:
		detail = (erreur.stderr or b"")
		if isinstance(detail, bytes):
			detail = detail.decode("utf-8", "replace")
		sys.stderr.write("pkg2alpm : échec de tar sur %s : %s\n"
		                 % (argv[1], detail.strip() or erreur))
		return 1
	except (OSError, ErreurUCL, KeyError) as erreur:
		sys.stderr.write("pkg2alpm : échec sur %s : %s\n" % (argv[1], erreur))
		return 1
	return 0


if __name__ == "__main__":
	sys.exit(main(sys.argv))
