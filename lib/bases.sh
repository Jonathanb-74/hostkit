# shellcheck shell=bash
# Bases MariaDB : un compte réservé à chaque projet, en développement comme en production.
# Chargé par bin/hostkit après lib/commun.sh.
#
# En développement, l'accès de chaque projet est dans ~/.config/hostkit/bases/<nom>.cnf (600).
# Le compte de ~/.my.cnf voit toutes les bases : il ne doit jamais aller dans un .env.

BASES_DIR="$HOME/.config/hostkit/bases"

fichier_acces_base() { printf '%s/%s.cnf' "$BASES_DIR" "$1"; }
mdp_du_cnf() { sed -n 's/^password="\(.*\)"$/\1/p' "$1"; }

# creer_compte_base <base> <mot de passe> [motif] : crée la base et son compte web_<base>, limité à elle.
# <motif> ajoute d'autres bases. Dans GRANT, « _ » est un joker : il est échappé.
creer_compte_base() {
  local base="$1" mdp="$2" motif="${3:-}" c="web_$1" sql
  case "$base" in mysql|sys|information_schema|performance_schema) die "nom réservé par MariaDB : $base" ;; esac
  sql="CREATE DATABASE IF NOT EXISTS \`$base\` CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
CREATE OR REPLACE USER '$c'@'localhost' IDENTIFIED BY '$mdp';
GRANT ALL PRIVILEGES ON \`${base//_/\\_}\`.* TO '$c'@'localhost';"
  [[ -z "$motif" ]] || sql+="
GRANT ALL PRIVILEGES ON \`${motif//_/\\_}\`.* TO '$c'@'localhost';"
  # Par l'entrée standard : le mot de passe n'apparaît pas dans la liste des processus
  sudo mariadb <<<"$sql" || die "création de la base impossible"
}

# env_avec_base <base> <mot de passe> <laravel 0|1> [connexion] : recopie un .env en y mettant l'accès à
# la base. <connexion> remplace aussi DB_CONNECTION, sauf s'il désigne déjà MariaDB ou MySQL.
env_avec_base() {
  local base="$1" mdp="$2" laravel="$3" connexion="${4:-}" ligne cle vues=" "
  while IFS= read -r ligne || [[ -n "$ligne" ]]; do
    if [[ "$ligne" =~ ^[[:space:]]*(DB_CONNECTION|DB_HOST|DB_PORT|DB_SOCKET|DB_DATABASE|DB_USERNAME|DB_PASSWORD|DB_URL|DATABASE_URL)= ]]; then
      cle="${BASH_REMATCH[1]}"
      case "$cle" in
        DB_CONNECTION) if [[ -n "$connexion" && ! "$ligne" =~ =[\"\']?(mysql|mariadb) ]]; then ligne="DB_CONNECTION=$connexion"; fi ;;
        DB_HOST)     ligne="DB_HOST=localhost" ;;
        DB_PORT)     ligne="DB_PORT=3306" ;;
        DB_DATABASE) ligne="DB_DATABASE=$base" ;;
        DB_USERNAME) ligne="DB_USERNAME=web_$base" ;;
        DB_PASSWORD) ligne="DB_PASSWORD=$mdp" ;;
        # Une adresse complète contiendrait les anciens accès, et passerait avant les autres réglages
        *)           ligne="# $cle retiré par hostkit" ;;
      esac
      [[ "$vues" != *" $cle "* ]] || continue
      vues+="$cle "
    fi
    printf '%s\n' "$ligne"
  done
  (( laravel )) || return 0
  [[ -z "$connexion" || "$vues" == *" DB_CONNECTION "* ]] || echo "DB_CONNECTION=$connexion"
  [[ "$vues" == *" DB_DATABASE "* ]] || echo "DB_DATABASE=$base"
  [[ "$vues" == *" DB_USERNAME "* ]] || echo "DB_USERNAME=web_$base"
  [[ "$vues" == *" DB_PASSWORD "* ]] || echo "DB_PASSWORD=$mdp"
}

# Valeur d'un .env, sans les guillemets
env_lire() { sed -nE "s/^[[:space:]]*$2=//p" "$1" | tail -n 1 | tr -d "\"'\r"; }

# regler_env_dev <nom> <base> <mot de passe> <forcer 0|1> : met l'accès dans le .env d'un projet Laravel.
# Un .env qui a déjà un accès n'est remplacé que sur demande, après copie de l'ancien.
regler_env_dev() {
  local nom="$1" base="$2" mdp="$3" forcer="$4" dir source nouveau
  dir=$(dossier_projet "$nom"); source="$dir/.env"
  if [[ ! -f "$dir/artisan" ]]; then
    info "Accès à mettre dans la configuration du projet : $(fichier_acces_base "$nom")"; return 0
  fi
  if [[ ! -f "$source" ]]; then
    source="$dir/.env.example"
    [[ -f "$source" ]] || { info "Pas de .env ni de .env.example : relance 'hostkit db $nom' quand il existera"; return 0; }
  elif [[ "$(env_lire "$source" DB_USERNAME)" == "web_$base" && "$(env_lire "$source" DB_PASSWORD)" == "$mdp" ]]; then
    info ".env déjà réglé sur ce compte"; return 0
  elif (( ! forcer )) && ! { [[ "$(env_lire "$source" DB_CONNECTION)" =~ ^(mysql|mariadb)$ ]] \
      && [[ -z "$(env_lire "$source" DB_PASSWORD)$(env_lire "$source" DB_URL)" ]]; }; then
    info "Le .env a déjà un autre accès : il n'a pas été changé. Pour utiliser ce compte : hostkit db $nom --env"; return 0
  else
    ( umask 077; cp "$source" "$BASES_DIR/$nom.env.avant"; chmod 600 "$BASES_DIR/$nom.env.avant" ) || die "copie de l'ancien .env impossible"
  fi
  nouveau=$(mktemp "$dir/.env.hostkit.XXXXXX")
  { env_avec_base "$base" "$mdp" 1 mariadb < "$source" > "$nouveau" && mv "$nouveau" "$dir/.env"; } \
    || { rm -f "$nouveau"; die "écriture du .env impossible"; }
  if [[ "$source" == *.example ]]; then
    info ".env créé à partir de .env.example, avec l'accès à la base. Reste à faire : php artisan key:generate"
  else
    info "Accès à la base mis dans le .env (ancien fichier : $BASES_DIR/$nom.env.avant)"
  fi
}

# do_db <nom> [forcer 0|1] : base d'un projet de développement
do_db() {
  local nom="$1" forcer="${2:-0}" base="${1//-/_}" cnf mdp=""
  cnf=$(fichier_acces_base "$nom")
  if [[ -f "$cnf" ]]; then mdp=$(mdp_du_cnf "$cnf"); fi
  if [[ -n "$mdp" ]] && mariadb --defaults-file="$cnf" "$base" -e 'SELECT 1' >/dev/null 2>&1; then
    info "Base '$base' déjà configurée"
  else
    [[ -n "$mdp" ]] || mdp=$(openssl rand -hex 24)
    # Les tests automatiques utilisent souvent une base à part : <base>_test, <base>_testing...
    creer_compte_base "$base" "$mdp" "${base}_test%"
    ( umask 077; mkdir -p "$BASES_DIR"; printf '[client]\nuser=web_%s\npassword="%s"\n' "$base" "$mdp" > "$cnf" ) \
      || die "enregistrement des identifiants impossible"
    info "Base '$base' prête, avec le compte web_$base réservé à ce projet"
  fi
  conf_set "$nom" DB "$base"
  regler_env_dev "$nom" "$base" "$mdp" "$forcer"
  vert "Base : $base (compte web_$base, limité à cette base et à ses bases de test ${base}_test...)"
}
