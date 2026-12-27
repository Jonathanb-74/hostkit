#!/usr/bin/env bash
# Vérifie le .env remis lors d'une reconstruction, et les refus. Rien n'est installé.
# shellcheck disable=SC2034,SC2317,SC2329
set -euo pipefail
HOSTKIT_DIR="$(dirname "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")")"
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
echecs=0
egal() { if [[ "$2" == "$3" ]]; then echo "ok     $1"; else echo "ÉCHEC  $1 : attendu '$3', obtenu '$2'"; echecs=1; fi; }

CONF_DIR="$T/conf"; PAGE_NOM=etat; mkdir -p "$CONF_DIR" "$T/blog/site"
die() { echo "Erreur : $*" >&2; exit 1; }; info() { :; }
sudo() { if [[ "$1" == mariadb ]]; then echo "${BASES:-}"; else "$@"; fi; }
conf_file() { echo "$CONF_DIR/$1.env"; }
conf_get() { sed -n "s/^$2=//p" "$(conf_file "$1")" 2>/dev/null || true; }
est_protege() { [[ "$1" == mgmt ]]; }
compte_site() { echo "hostkit-test-inexistant-$1"; }
racine_site() { echo "$T/$1"; }
en_compte() { local n="$1" s="$2"; shift 2; (cd "$T/$n/$s" && "$@"); }
en_site() { local n="$1"; shift; en_compte "$n" site "$@"; }
# shellcheck source=../lib/bases.sh
source "$HOSTKIT_DIR/lib/bases.sh"
# shellcheck source=../lib/reconstruction.sh
source "$HOSTKIT_DIR/lib/reconstruction.sh"

echo "DB=blog" > "$CONF_DIR/blog.env"
printf '[client]\nuser=web_blog\npassword="nouveau"\n' > "$T/blog/.my.cnf"
touch "$T/blog/site/artisan"
# Sans retour à la ligne final, avec un doublon, une adresse complète et des caractères spéciaux
printf 'APP_KEY=base64:abc=\n# note\nDB_HOST=10.0.0.1\nDB_DATABASE=vieille\nDB_PASSWORD="a\\b c"\nDB_PASSWORD=double\nDB_URL=mysql://u:p@h/b\nMAIL="x \\$y `id` # z"\nFIN=1' > "$T/ancien"
remettre_env blog "$T/ancien"
F="$T/blog/site/.env"
egal "clé de l'application gardée" "$(grep '^APP_KEY=' "$F")" "APP_KEY=base64:abc="
# shellcheck disable=SC2016
egal "caractères spéciaux intacts" "$(grep '^MAIL=' "$F")" 'MAIL="x \$y `id` # z"'
egal "dernière ligne gardée" "$(grep '^FIN=' "$F")" "FIN=1"
egal "nouveaux accès à la base" "$(grep '^DB_' "$F" | sort | paste -sd' ')" "DB_DATABASE=blog DB_HOST=localhost DB_PASSWORD=nouveau DB_USERNAME=web_blog"
egal "anciens accès absents" "$(grep -cE 'u:p@h|double|a\\b' "$F" || true)" 0
egal "lisible par le site seulement" "$(stat -c %a "$F")" 600
echo "GIT=x" > "$CONF_DIR/blog.env"
remettre_env blog "$T/ancien"
egal "site sans base : .env inchangé" "$(diff <(cat "$T/ancien"; echo) "$F" && echo oui)" oui

egal "refus : déjà installé" "$(obstacle_reconstruction blog)" "déjà installé"
echo "RECONSTRUCTION=20270115-023412" >> "$CONF_DIR/blog.env"
egal "reprise permise" "$(obstacle_reconstruction blog)" ""
mkdir "$T/reste"
egal "refus : dossier existant" "$(obstacle_reconstruction reste)" "restes d'une ancienne installation"
egal "refus : base existante" "$(BASES=mon_site obstacle_reconstruction mon-site)" "une base 'mon_site' existe déjà"
egal "refus : nom réservé" "$(obstacle_reconstruction etat)" "nom impossible ici"
egal "site absent : possible" "$(obstacle_reconstruction neuf)" ""
exit "$echecs"
