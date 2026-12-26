#!/usr/bin/env bash
# Vérifie le choix des destinations, l'envoi et la récupération avec un vrai dépôt restic, dans un
# dossier temporaire et sans droits root. Ni SFTP ni S3 ne sont contactés.
# shellcheck disable=SC2034,SC2317,SC2329
set -euo pipefail
HOSTKIT_DIR="$(dirname "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")")"
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
export HOME="$T"
echecs=0
egal() { if [[ "$2" == "$3" ]]; then echo "ok     $1"; else echo "ÉCHEC  $1 : attendu '$3', obtenu '$2'"; echecs=1; fi; }

CONF_DIR="$T/conf"; SAUVEGARDES_BASES="$T/bases"; SAUVEGARDES_FICHIERS="$T/fichiers"; mkdir -p "$CONF_DIR"
die() { echo "Erreur : $*" >&2; exit 1; }
rouge() { echo "$*" >&2; }; vert() { echo "$*"; }; info() { :; }
conf_get() { sed -n "s/^$2=//p" "$CONF_DIR/$1.env" 2>/dev/null || true; }
# shellcheck source=../lib/restauration.sh
source "$HOSTKIT_DIR/lib/restauration.sh"
# shellcheck source=../lib/destinations.sh
source "$HOSTKIT_DIR/lib/destinations.sh"

for bon in nas s3 mon-nas-2; do egal "nom accepté : $bon" "$( (valider_dest "$bon") 2>/dev/null && echo oui)" oui; done
for mauvais in "" aucune defaut cle NAS ../x 'a b' a,b -x; do
  egal "nom refusé : '$mauvais'" "$( (valider_dest "$mauvais") 2>/dev/null || echo non)" non
done

echo "DEFAUT=nas" > "$CONF_DIR/_destinations.env"
echo "NOM=a" > "$CONF_DIR/a.env"; echo "DESTINATIONS=nas,s3" > "$CONF_DIR/b.env"; echo "DESTINATIONS=aucune" > "$CONF_DIR/c.env"
choix() { dest_du_site "$1" | paste -sd' '; }
egal "choix par défaut" "$(choix a)" "nas"
egal "deux destinations" "$(choix b)" "nas s3"
egal "aucune, malgré le choix par défaut" "$(choix c)" ""
rm "$CONF_DIR/_destinations.env"
egal "sans choix par défaut" "$(choix a)" ""

if ! command -v restic >/dev/null; then echo "(restic absent : envoi et récupération non vérifiés)"; exit "$echecs"; fi

conf_file() { echo "$CONF_DIR/$1.env"; }
dest_serveurs() { ls "$T/depot-$1"; }
# Un dépôt local remplace SFTP et S3 ; sudo est neutralisé
sudo() { "$@"; }
valider_nom() { :; }
DEST_DIR="$T/dest"; DEST_CLE="$DEST_DIR/cle"; mkdir -p "$DEST_DIR"; echo essai > "$DEST_CLE"
for d in nas s3; do printf 'TYPE=s3\nDEPOT=%s\n' "$T/depot-$d/$(hostname -s)" > "$DEST_DIR/$d.conf"; done
en_restic() {
  local d="$1"; shift
  (cd "${RESTIC_DANS:-.}"
    RESTIC_PASSWORD_FILE="${RESTIC_CLE:-$DEST_CLE}" RESTIC_CACHE_DIR="$T/cache" RESTIC_REPOSITORY="${RESTIC_DEPOT:-$(dest_lire "$d" DEPOT)}" restic "$@")
}
# Les chemins de préparation sont ceux de root : on les déplace dans le dossier temporaire
for f in envoyer telecharger_copie; do eval "$(declare -f "$f" | sed "s#/var/backups/hostkit#$T/tampon#g")"; done
mkdir -p "$T/tampon"

DATE=20270115-023412
mkdir -p "$SAUVEGARDES_BASES/b" "$SAUVEGARDES_FICHIERS/b/$DATE/photos"
echo "INSERT 1;" | gzip > "$SAUVEGARDES_BASES/b/$DATE.sql.gz"; echo "A=1" > "$SAUVEGARDES_BASES/b/$DATE.env"; echo "PROFIL=prod" > "$SAUVEGARDES_BASES/b/$DATE.fiche"
echo image > "$SAUVEGARDES_FICHIERS/b/$DATE/photos/1.jpg"

egal "destination jamais préparée : échec signalé" "$(envoyer b 2>&1 >/dev/null | grep -c 'jamais préparée' || true)" 2
for d in nas s3; do dest_tester "$d" >/dev/null; done
egal "envoi vers les deux" "$(envoyer b >/dev/null 2>&1 && ls "$DEST_ETAT" | paste -sd' ')" "b.nas b.s3"
egal "préparation effacée" "$(ls "$T/tampon/envoi")" ""
echo autre > "$T/autre"
egal "autre clé refusée" "$( (DEST_CLE="$T/autre"; dest_tester nas) 2>&1 | grep -c 'autre clé' || true)" 1
egal "copie listée à la bonne date" "$(dest_recuperer s3 b | awk '/^[0-9]/ {print $3}')" "$DATE"
egal "copie déjà présente : rien à télécharger" "$(dest_recuperer s3 b "$DATE" </dev/null | grep -c 'déjà sur le serveur' || true)" 1
mv "$SAUVEGARDES_BASES" "$T/avant-bases"; mv "$SAUVEGARDES_FICHIERS" "$T/avant-fichiers"
avis=$(PROFIL=dev dest_recuperer s3 b "$DATE" 2>&1 >/dev/null) || true
egal "dev : copie de production signalée" "$(grep -c 'vraies données de production' <<< "$avis")" 1
egal "base récupérée" "$(zcat "$SAUVEGARDES_BASES/b/$DATE.sql.gz")" "INSERT 1;"
egal ".env récupéré" "$(cat "$SAUVEGARDES_BASES/b/$DATE.env")" "A=1"
egal "fiche récupérée" "$(cat "$SAUVEGARDES_BASES/b/$DATE.fiche")" "PROFIL=prod"
egal "fichiers récupérés" "$(diff -r "$T/avant-fichiers" "$SAUVEGARDES_FICHIERS" && echo oui)" oui

# Un ancien serveur, avec une autre clé, dans la même destination
echo ancienne > "$T/cle-ancienne"
(cd "$T/avant-fichiers" && export RESTIC_REPOSITORY="$T/depot-nas/ancien" RESTIC_PASSWORD_FILE="$T/cle-ancienne" RESTIC_CACHE_DIR="$T/cache" \
  && restic init -q && restic backup -q . --tag perdu --time "2027-01-10 02:34:12")
ecrire_root() { cat > "$2"; }
recup() { (dest_recuperer nas "$@") </dev/null 2>&1 || true; }
egal "serveurs proposés" "$(recup | grep -c -e '^  ancien$' -e '(nom de ce serveur)')" 2
egal "projet absent d'ici : autres serveurs proposés" "$(recup perdu | grep -c '^  ancien$')" 1
egal "clé demandée" "$(recup perdu --serveur ancien | grep -c 'il faut la clé')" 1
egal "dev : avertissement avant la clé" "$(PROFIL=dev recup perdu --serveur ancien | grep -c 'serveur de développement')" 1
egal "prod : pas d'avertissement" "$(PROFIL=prod recup perdu --serveur ancien | grep -c 'serveur de développement' || true)" 0
echo fausse > "$DEST_DIR/cle-ancien"
egal "mauvaise clé refusée" "$(recup perdu --serveur ancien | grep -c "n'ouvre pas")" 1
egal "mauvaise clé non gardée" "$([[ -e "$DEST_DIR/cle-ancien" ]] || echo non)" non
cp "$T/cle-ancienne" "$DEST_DIR/cle-ancien"
egal "projets de l'ancien serveur" "$(recup --serveur ancien | grep -c '^  perdu .*10/01/2027 02:34')" 1
egal "copies de l'ancien serveur" "$(recup perdu --serveur ancien | awk '/^[0-9]/ {print $3}')" "20270110-023412"
exit "$echecs"
