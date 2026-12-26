#!/usr/bin/env bash
# Vérifie la détection des tâches de fond, avec un faux site et un faux artisan.
set -euo pipefail

HOSTKIT_DIR="$(dirname "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")")"
# shellcheck source=../lib/commun.sh
source "$HOSTKIT_DIR/lib/commun.sh"
# shellcheck source=../lib/prod.sh
source "$HOSTKIT_DIR/lib/prod.sh"

t=$(mktemp -d)
trap 'rm -rf "$t"' EXIT
mkdir -p "$t/site/vendor" "$t/site/app" "$t/site/routes"
touch "$t/site/vendor/autoload.php" "$t/site/artisan"

# Remplace les accès au serveur
PLANIFIE=""; FILE=database; DIFFUSION=log; WS=""
en_site() {
  shift
  case "$*" in
    "php artisan schedule:list") echo "${PLANIFIE:-INFO  No scheduled tasks have been defined.}" ;;
    "php artisan config:show queue.default") echo "  queue.default .. $FILE" ;;
    "php artisan config:show broadcasting.default") echo "  broadcasting.default .. $DIFFUSION" ;;
    *) ( cd "$t/site" && "$@" ) ;;
  esac
}
tester() { test "$2" "$3"; }
fichier_programmes() { echo "$t/programmes.conf"; }
dossier_projet() { echo "$t/site"; }
conf_get() { echo "$WS"; }

taches_declarees() { echo "$DECLARE"; }; DECLARE=""

echecs=0
essai() {
  local titre="$1" attendu="$2" obtenu
  obtenu=$(signaler_taches blog | grep -o 'hostkit w.*' | paste -sd'|') || true
  if [[ "$obtenu" == "$attendu" ]]; then echo "ok     $titre"
  else echo "ÉCHEC  $titre : attendu '$attendu', obtenu '$obtenu'"; echecs=1; fi
}

essai "aucun besoin" ""
PLANIFIE='0 * * * * php artisan x .. Next Due: dans 40 minutes'
essai "planificateur" "hostkit workers blog scheduler"
echo '<?php use Illuminate\Contracts\Queue\ShouldQueue;' > "$t/site/app/Import.php"
essai "import seul, sans file d'attente" "hostkit workers blog scheduler"
echo '<?php class Envoi extends Base implements A, ShouldQueue {}' > "$t/site/app/Envoi.php"
essai "planificateur et worker" "hostkit workers blog scheduler worker"
FILE=sync
essai "file immédiate : pas de worker" "hostkit workers blog scheduler"
FILE=database; DIFFUSION=reverb
essai "reverb sans port" "hostkit web blog --ws-proxy <port libre>|hostkit workers blog scheduler worker reverb"
WS=8080
printf '[program:blog-scheduler]\ncommand=x\n[program:blog]\ncommand=/usr/bin/php8.5 %s/bin/demon.php\n' "$t/site" > "$t/programmes.conf"
essai "conserve les tâches installées" "hostkit workers blog scheduler demon:bin/demon.php worker reverb"
printf '[program:blog-%s]\ncommand=x\n' scheduler worker reverb > "$t/programmes.conf"
essai "tout est déjà lancé" ""
printf 'numprocs=3\n[program:blog-worker]\ncommand=x\nnumprocs=2\n[program:blog-reverb]\ncommand=x\nnumprocs=4\n' > "$t/programmes.conf"
essai "plusieurs workers suffisent" "hostkit workers blog worker:2 reverb scheduler"

# Le projet déclare ses tâches : on ne devine plus rien
mkdir "$t/site/.git"; rm "$t/programmes.conf"
DECLARE="scheduler demon:bin/collecte.php"
essai "tâches déclarées" "hostkit workers blog scheduler demon:bin/collecte.php"
printf '[program:blog]\ncommand=/usr/bin/php8.5 %s/bin/collecte.php\n' "$t/site" > "$t/programmes.conf"
essai "démon déjà lancé" "hostkit workers blog demon:bin/collecte.php scheduler"
printf '[program:blog-scheduler]\ncommand=x\n[program:blog-worker]\ncommand=x\nnumprocs=1\n' > "$t/programmes.conf"
DECLARE="scheduler worker:2"
essai "un worker de plus demandé" "hostkit workers blog scheduler worker:2"
sed -i 's/numprocs=1/numprocs=2/' "$t/programmes.conf"
essai "nombre de workers atteint" ""
DECLARE="scheduler worker:1"
essai "plus de workers que demandé" ""
DECLARE="aucune"
essai "aucune tâche déclarée" ""
for bon in "scheduler worker reverb" "scheduler worker:2" "worker:10" "demon:bin/x.php" aucune; do
  if valider_taches "$bon"; then echo "ok     accepté : $bon"; else echo "ÉCHEC  $bon"; echecs=1; fi
done
for mauvais in "schedulr" "demon:" "demon:/etc/x.php" "demon:../x.php" "demon:a.php demon:b.php" "worker;reboot" \
    "worker:" "worker:0" "worker:11" "worker:02" "worker:deux" "worker:2x" "workers" "worker worker:2"; do
  if valider_taches "$mauvais"; then echo "ÉCHEC  accepté à tort : $mauvais"; echecs=1; else echo "ok     refusé : $mauvais"; fi
done
exit "$echecs"
