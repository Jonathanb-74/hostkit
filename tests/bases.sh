#!/usr/bin/env bash
# Vérifie l'accès de chaque projet à sa base, dans un faux dossier personnel et avec un faux MariaDB.
# shellcheck disable=SC2034,SC2317,SC2329
set -euo pipefail
HOSTKIT_DIR="$(dirname "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")")"
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
HOME="$T/home"; mkdir -p "$HOME" "$T/projets/mon-blog"
echecs=0
egal() { if [[ "$2" == "$3" ]]; then echo "ok     $1"; else echo "ÉCHEC  $1 : attendu '$3', obtenu '$2'"; echecs=1; fi; }
die() { echo "Erreur : $*" >&2; exit 1; }; info() { echo "$*"; }; vert() { echo "$*"; }
conf_set() { :; }
dossier_projet() { echo "$T/projets/$1"; }
sudo() { cat > "$T/sql"; }
mariadb() { [[ -n "${CONNEXION:-}" ]]; }
# shellcheck source=../lib/bases.sh
source "$HOSTKIT_DIR/lib/bases.sh"
D="$T/projets/mon-blog"; CNF="$BASES_DIR/mon-blog.cnf"
lancer() { do_db mon-blog "${1:-0}" > "$T/sortie"; }
acces() { grep '^DB_' "$D/.env" | sort | paste -sd' '; }

lancer
MDP=$(mdp_du_cnf "$CNF")
egal "accès lisible par l'administrateur seulement" "$(stat -c %a "$CNF")" 600
egal "droits limités à la base et à ses tests" "$(grep -o 'ON .* TO' "$T/sql" | paste -sd' ')" 'ON `mon\_blog`.* TO ON `mon\_blog\_test%`.* TO'
egal "projet sans Laravel : pas de .env" "$(find "$D" -type f | wc -l)" 0
touch "$D/artisan"
ATTENDU="DB_CONNECTION=mariadb DB_DATABASE=mon_blog DB_HOST=localhost DB_PASSWORD=$MDP DB_USERNAME=web_mon_blog"

printf 'APP_KEY=\nDB_CONNECTION=sqlite\n# DB_HOST=127.0.0.1\n' > "$D/.env.example"
CONNEXION=1; rm "$T/sql"; lancer
egal "compte déjà bon : rien recréé" "$(ls "$T/sql" 2>/dev/null)" ""
egal ".env créé depuis le modèle" "$(acces)" "${ATTENDU/DB_HOST=localhost /}"
egal ".env protégé" "$(stat -c %a "$D/.env")" 600

printf 'APP_KEY=x\nDB_CONNECTION=mariadb\nDB_HOST=127.0.0.1\nDB_DATABASE=a\nDB_USERNAME=root\nDB_PASSWORD=\nFIN="a b"\n' > "$D/.env"
lancer
egal ".env sans mot de passe : rempli" "$(acces)" "$ATTENDU"
egal "reste du .env gardé" "$(grep -v '^DB_' "$D/.env" | paste -sd' ')" 'APP_KEY=x FIN="a b"'

for cas in "DB_CONNECTION=mariadb\nDB_USERNAME=dev\nDB_PASSWORD=ancien" "DB_CONNECTION=sqlite" "DB_CONNECTION=mysql\nDB_URL=mysql://u:p@h/b"; do
  printf "$cas\n" > "$D/.env"; cp "$D/.env" "$T/avant"
  lancer
  egal "autre accès conservé : ${cas%%\\n*}" "$(cmp "$D/.env" "$T/avant" && grep -c -- '--env' "$T/sortie")" 1
done
lancer 1
egal "remplacé sur demande" "$(grep -c "^DB_PASSWORD=$MDP$" "$D/.env")/$(grep -c 'mysql://' "$D/.env")" 1/0
egal "ancien .env gardé" "$(cmp "$T/avant" "$BASES_DIR/mon-blog.env.avant" && stat -c %a "$BASES_DIR/mon-blog.env.avant")" 600
CONNEXION=""; lancer
egal "compte perdu : recréé avec le même mot de passe" "$(grep -c "BY '$MDP'" "$T/sql")/$(grep -c 'déjà réglé' "$T/sortie")" 1/1
egal "mot de passe jamais affiché" "$(grep -c "$MDP" "$T/sortie")" 0
egal "aucun fichier oublié dans le projet" "$(find "$D" -name '.env.hostkit*' | wc -l)" 0
exit "$echecs"
