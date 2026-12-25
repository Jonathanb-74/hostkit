#!/usr/bin/env bash
# Vérifie le choix des fichiers à sauvegarder et la copie des bases SQLite, dans un dossier temporaire.
set -euo pipefail
HOSTKIT_DIR="$(dirname "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")")"
# shellcheck source=../lib/fichiers.sh
source "$HOSTKIT_DIR/lib/fichiers.sh"
echecs=0
egal() { if [[ "$2" == "$3" ]]; then echo "ok     $1"; else echo "ÉCHEC  $1 : attendu '$3', obtenu '$2'"; echecs=1; fi; }

for bon in data public/uploads data/base.sqlite storage/app/private; do
  egal "accepté : $bon" "$(valider_chemin_sauvegarde "$bon" && echo oui)" oui
done
for mauvais in /etc ../x a/../../b . .env .git a//b '$(id)' 'a b' -rf; do
  egal "refusé : $mauvais" "$(valider_chemin_sauvegarde "$mauvais" || echo non)" non
done

tri() { printf '%s\n' "$@" | trier_fichiers_hors_git | paste -sd' '; }
egal "rien à signaler" "$(tri .env vendor/ node_modules/ public/build/ public/storage storage/framework/views/a.php storage/logs/laravel.log bootstrap/cache/config.php)" ""
egal "fichiers envoyés" "$(tri public/uploads/ storage/app/private/pdf/ storage/logs/)" "public/uploads storage/app/private/pdf"
egal "base SQLite sans ses fichiers annexes" "$(tri data/x.sqlite data/x.sqlite-wal data/x.sqlite-shm)" "data/x.sqlite"
egal "regroupement par dossier" "$(tri photos/1.jpg photos/2.jpg)" "photos"

# Base SQLite en cours d'écriture : les dernières lignes sont encore dans le journal (-wal)
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
mkdir -p "$T/data/sous" "$T/sortie"; echo "simple texte" > "$T/data/note.db"
# shellcheck disable=SC2016
n=$(cd "$T" && php -r '
  $p = new PDO("sqlite:data/sous/x.sqlite"); $p->exec("PRAGMA journal_mode=WAL"); $p->exec("CREATE TABLE t(a)");
  $p->exec("INSERT INTO t VALUES (1),(2),(3)");
  passthru("php -r ".escapeshellarg($argv[1])." -- sortie data");' -- "$PHP_COPIE_SQLITE")
egal "SQLite : seule la vraie base est copiée" "$n" "data/sous/x.sqlite"
# shellcheck disable=SC2016
egal "SQLite : copie complète" "$(php -r 'echo (new PDO("sqlite:".$argv[1]))->query("SELECT count(*) FROM t")->fetchColumn();' -- "$T/sortie/data/sous/x.sqlite")" 3
exit "$echecs"
