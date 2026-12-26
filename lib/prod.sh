# shellcheck shell=bash
# Profil prod : un compte système par site, mises à jour et sauvegardes.
# Chargé par bin/hostkit après lib/commun.sh.
#
#   /srv/www/<nom>/        dossier personnel du compte web-<nom>
#   /srv/www/<nom>/site    code du site (dépôt git)
#   /srv/www/<nom>/tmp     fichiers temporaires et sessions PHP
#
# Tout ce qui touche aux fichiers d'un site est exécuté sous son compte : ils ont ainsi
# toujours le même propriétaire.

SAUVEGARDES_BASES="/var/backups/hostkit/bases"

est_site()    { [[ "$PROFIL" == "prod" ]] && ! est_protege "$1"; }
compte_site() { printf 'web-%s' "$1"; }
racine_site() { printf '%s/%s' "$WWW_DIR" "$1"; }

dossier_projet() {
  if est_site "$1"; then printf '%s/site' "$(racine_site "$1")"; else printf '%s/%s' "$PROJETS_DIR" "$1"; fi
}

php_site() { local v; v=$(conf_get "$1" PHP); printf '%s' "${v:-$PHP_VERSION}"; }

socket_projet() {
  if est_site "$1"; then printf '/run/php/hostkit-%s.sock' "$1"; else printf '%s' "$PHP_SOCK"; fi
}

# en_compte <nom> <sous-dossier> <commande>... : exécute sous le compte du site.
# Environnement réduit ; ~/bin/php pointe vers la version de PHP du site.
en_compte() {
  local nom="$1" sous="$2" r c; shift 2
  r=$(racine_site "$nom"); c=$(compte_site "$nom")
  # shellcheck disable=SC2016
  ( cd / && sudo -n -u "$c" -- env -i HOME="$r" USER="$c" LOGNAME="$c" LANG=C.UTF-8 TMPDIR="$r/tmp" \
      PATH="$r/bin:/usr/local/bin:/usr/bin:/bin" \
      bash -c 'cd "$1" || exit 1; shift; exec "$@"' bash "$r/$sous" "$@" )
}
# Dans le dossier du projet : sous le compte du site en prod, sous l'administrateur sinon
en_site() {
  local nom="$1"; shift
  if est_site "$nom"; then en_compte "$nom" site "$@"; else ( cd "$(dossier_projet "$nom")" && "$@" ); fi
}

# Test de fichier (-f, -d...) dans un projet, sous le bon compte
tester() {
  if est_site "$1"; then en_compte "$1" . test "$2" "$3"; else test "$2" "$3"; fi
}

# ----------------------------------------------------------- compte et pool --
exiger_site() {
  valider_nom "${1:-}"
  est_site "$1" || die "commande réservée aux sites du profil prod"
  id "$(compte_site "$1")" >/dev/null 2>&1 || die "site '$1' introuvable (hostkit list)"
}

creer_compte() {
  local nom="$1" c r
  c=$(compte_site "$nom"); r=$(racine_site "$nom")
  if id "$c" >/dev/null 2>&1; then
    [[ "$(getent passwd "$c" | cut -d: -f6)" == "$r" ]] || die "le compte $c existe déjà avec un autre dossier"
    info "Compte existant : $c"
  else
    [[ ! -e "$r" ]] || die "$r existe déjà sans le compte $c"
    sudo useradd --create-home --home-dir "$r" --shell /usr/sbin/nologin --user-group "$c" \
      || die "création du compte $c impossible"
    info "Compte créé : $c (sans sudo, sans connexion directe)"
  fi
  # Apache lit les fichiers statiques grâce au groupe du site ; les autres sites n'ont aucun accès
  sudo chmod 750 "$r"
  if ! id -nG www-data | tr ' ' '\n' | grep -qx "$c"; then
    sudo usermod -aG "$c" www-data
    sudo systemctl restart apache2
  fi
  en_compte "$nom" . mkdir -p -m 700 bin tmp .ssh
}

# Pool PHP-FPM du site, dans la version de PHP choisie
installer_pool() {
  local nom="$1" v="$2" pool tmp sortie autre va change=0
  command -v "php-fpm$v" >/dev/null || die "PHP $v n'est pas installé (paquets php$v-fpm, php$v-cli...)"
  pool="/etc/php/$v/fpm/pool.d/hostkit-$nom.conf"
  tmp=$(mktemp)
  rendre php-fpm/pool-site.conf NOM="$nom" COMPTE="$(compte_site "$nom")" RACINE="$(racine_site "$nom")" \
    SOCKET="$(socket_projet "$nom")" > "$tmp" || die "modèle de pool invalide"

  # Changement de version : l'ancien pool libère d'abord le socket
  for autre in /etc/php/*/fpm/pool.d/"hostkit-$nom.conf"; do
    [[ -f "$autre" && "$autre" != "$pool" ]] || continue
    va="${autre#/etc/php/}"; va="${va%%/*}"
    sudo rm -f "$autre"
    sudo systemctl reload "php$va-fpm"
  done

  cmp -s "$tmp" "$pool" || change=1
  if (( change )); then
    sudo install -m 644 "$tmp" "$pool"
    if ! sortie=$(sudo "php-fpm$v" -t 2>&1); then
      sudo rm -f "$pool" "$tmp"; rouge "$sortie"; die "configuration PHP-FPM invalide, pool retiré"
    fi
    sudo systemctl reload "php$v-fpm"
    info "PHP $v : pool du site actif"
  fi
  rm -f "$tmp"
  en_compte "$nom" . ln -sfn "/usr/bin/php$v" bin/php
  conf_set "$nom" PHP "$v"
}

# --------------------------------------------------------------------- code --
# Clone le dépôt. Un dépôt privé passe par une clé de déploiement propre au site.
cloner_site() {
  local nom="$1" url="$2" ssh_url r cle
  r=$(racine_site "$nom")
  if en_compte "$nom" . test -d site/.git; then info "Code déjà présent, clone ignoré"; return 0; fi
  if en_compte "$nom" . test -e site; then die "$r/site existe déjà et n'est pas un dépôt git"; fi

  if ! en_compte "$nom" . env GIT_TERMINAL_PROMPT=0 git ls-remote -q "$url" HEAD >/dev/null 2>&1; then
    [[ "$url" =~ ^https://github\.com/([A-Za-z0-9._-]+)/([A-Za-z0-9._-]+)/?$ ]] \
      || die "dépôt inaccessible : $url"
    ssh_url="git@github.com:${BASH_REMATCH[1]}/${BASH_REMATCH[2]%.git}.git"
    if ! en_compte "$nom" . test -f .ssh/id_ed25519; then
      en_compte "$nom" . ssh-keygen -q -t ed25519 -N '' -C "hostkit-$nom" -f .ssh/id_ed25519
      en_compte "$nom" . git config --global core.sshCommand "ssh -o StrictHostKeyChecking=accept-new -o BatchMode=yes"
    fi
    if ! en_compte "$nom" . git ls-remote -q "$ssh_url" HEAD >/dev/null 2>&1; then
      cle=$(en_compte "$nom" . cat .ssh/id_ed25519.pub)
      rouge "Dépôt privé : le site n'y a pas encore accès."
      echo "1. Ouvre ${url%.git}/settings/keys/new"
      echo "2. Colle cette clé, sans cocher l'accès en écriture :"
      echo; echo "   $cle"; echo
      [[ -n "${CLE_ATTENDUE:-}" ]] || echo "3. Relance la même commande."
      exit 3
    fi
    url="$ssh_url"
  fi
  info "Clone de $url"
  en_compte "$nom" . git clone -q "$url" site || die "clone impossible"
  # Les commandes PREMIERE_FOIS du projet ne concernent que cette installation
  conf_set "$nom" PREMIERE_FOIS attente
}

# ------------------------------------------------------------ base et .env --
creer_base_site() {
  local nom="$1" base="${1//-/_}" c mdp
  case "$base" in mysql|sys|information_schema|performance_schema) die "nom réservé par MariaDB : $base" ;; esac
  c="web_$base"
  if en_compte "$nom" . test -f .my.cnf; then
    info "Base '$base' déjà configurée"
  else
    mdp=$(openssl rand -hex 24)
    # Requêtes par l'entrée standard : le mot de passe n'apparaît pas dans 'ps'.
    # Dans GRANT, « _ » est un joker : il est échappé pour ne viser que cette base.
    sudo mariadb <<<"CREATE DATABASE IF NOT EXISTS \`$base\` CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
CREATE OR REPLACE USER '$c'@'localhost' IDENTIFIED BY '$mdp';
GRANT ALL PRIVILEGES ON \`${base//_/\\_}\`.* TO '$c'@'localhost';" || die "création de la base impossible"
    # shellcheck disable=SC2016
    printf '[client]\nuser=%s\npassword="%s"\n' "$c" "$mdp" \
      | en_compte "$nom" . bash -c 'umask 077; cat > .my.cnf' || die "enregistrement des identifiants impossible"
    info "Base '$base' créée, réservée à ce site"
  fi
  conf_set "$nom" DB "$base"
}

# Crée le .env d'un site Laravel à partir de .env.example. Jamais modifié ensuite.
creer_env() {
  local nom="$1" base mdp ligne sortie=""
  en_site "$nom" test -f artisan || return 0
  if en_site "$nom" test -f .env; then info ".env existant conservé"; return 0; fi
  en_site "$nom" test -f .env.example || { info "Pas de .env.example : crée le .env à la main"; return 0; }
  while IFS= read -r ligne || [[ -n "$ligne" ]]; do
    [[ "$ligne" =~ ^#?[[:space:]]*(APP_ENV|APP_DEBUG|APP_URL|DB_CONNECTION|DB_HOST|DB_PORT|DB_DATABASE|DB_USERNAME|DB_PASSWORD)= ]] \
      || sortie+="$ligne"$'\n'
  done < <(en_site "$nom" cat .env.example)
  sortie+=$'\n'"APP_ENV=production"$'\n'"APP_DEBUG=false"$'\n'"APP_URL=http://$nom.$WEB_DOMAIN"$'\n'
  base=$(conf_get "$nom" DB)
  if [[ -n "$base" ]]; then
    mdp=$(en_compte "$nom" . sed -n 's/^password="\(.*\)"$/\1/p' .my.cnf)
    sortie+="DB_CONNECTION=mariadb"$'\n'"DB_HOST=localhost"$'\n'"DB_PORT=3306"$'\n'
    sortie+="DB_DATABASE=$base"$'\n'"DB_USERNAME=web_$base"$'\n'"DB_PASSWORD=$mdp"$'\n'
  fi
  # shellcheck disable=SC2016
  printf '%s' "$sortie" | en_site "$nom" bash -c 'umask 077; cat > .env' || die "écriture du .env impossible"
  info ".env créé (à compléter : $(racine_site "$nom")/site/.env)"
}

# ------------------------------------------------------------------- deploy --
# Fichier .hostkit à la racine du dépôt, facultatif. Lignes CLE=valeur :
#   APRES=<commande>    après les migrations (répétable), exécutée sous le compte du site
#   FRONT=non           ne pas compiler le front (npm)
#   VERIFIER=/chemin    page à tester à la fin (défaut : /)
WORKERS_MAX=10
# Nombre de workers demandés par une tâche : 'worker' (un seul) ou 'worker:<nombre>'
nombre_workers() {
  [[ "$1" != worker ]] || { echo 1; return 0; }
  [[ "$1" =~ ^worker:([1-9][0-9]?)$ ]] && (( BASH_REMATCH[1] <= WORKERS_MAX )) || return 1
  echo "${BASH_REMATCH[1]}"
}

# TACHES= : 'aucune', ou scheduler, worker[:<nombre>], reverb et au plus un demon:<script.php>
valider_taches() {
  local t demons=0 workers=0
  [[ "$1" != "aucune" ]] || return 0
  for t in $1; do
    case "$t" in
      scheduler|reverb) ;;
      worker*) nombre_workers "$t" >/dev/null || return 1
               workers=$((workers + 1)) ;;
      demon:?*) [[ "$t" =~ ^demon:[A-Za-z0-9._/-]+$ && "$t" != demon:/* && "$t" != *..* ]] || return 1
                demons=$((demons + 1)) ;;
      *) return 1 ;;
    esac
  done
  (( demons <= 1 && workers <= 1 ))
}

lire_recette() {
  local nom="$1" version="$2" ligne
  R_APRES=(); R_PREMIERE=(); R_FRONT="oui"; R_VERIFIER="/"
  en_site "$nom" git cat-file -e "$version:.hostkit" 2>/dev/null || return 0
  while IFS= read -r ligne || [[ -n "$ligne" ]]; do
    ligne="${ligne%$'\r'}"
    case "$ligne" in
      ""|"#"*)     ;;
      APRES=?*)    R_APRES+=("${ligne#*=}") ;;
      PREMIERE_FOIS=?*) R_PREMIERE+=("${ligne#*=}") ;;
      TACHES=?*)   valider_taches "${ligne#*=}" || die "TACHES invalide dans .hostkit : ${ligne#*=}" ;;
      SAUVEGARDER=aucune) ;;
      SAUVEGARDER=?*) valider_chemin_sauvegarde "${ligne#*=}" || die "SAUVEGARDER invalide dans .hostkit : ${ligne#*=}" ;;
      FRONT=oui|FRONT=non) R_FRONT="${ligne#*=}" ;;
      VERIFIER=/*) R_VERIFIER="${ligne#*=}" ;;
      *)           die "ligne non reconnue dans .hostkit : $ligne" ;;
    esac
  done < <(en_site "$nom" git show "$version:.hostkit")
}

# etape <titre> <commande>... : détail dans le journal ; tout s'arrête à la première erreur
etape() {
  local titre="$1"; shift
  info "$titre"
  printf '\n=== %s\n' "$titre" >> "$D_JOURNAL"
  if "$@" >> "$D_JOURNAL" 2>&1 </dev/null; then return 0; fi
  rouge "Échec : $titre"
  tail -n 25 "$D_JOURNAL" >&2
  echo >&2
  rouge "Mise à jour de '$D_NOM' interrompue."
  if (( D_MAINTENANCE )); then
    rouge "Le site reste en maintenance. Après correction : hostkit deploy $D_NOM --force"
  fi
  if [[ -n "$D_AVANT" ]]; then rouge "Version précédente du code : hostkit deploy $D_NOM --vers ${D_AVANT:0:10}"; fi
  if [[ -n "$D_SAUVEGARDE" ]]; then rouge "Base avant la mise à jour : $D_SAUVEGARDE"; fi
  rouge "Journal complet : $D_JOURNAL"
  exit 1
}

# Noms des variables de .env.example absentes de .env (jamais les valeurs)
variables_manquantes() {
  local nom="$1" version="$2"
  en_site "$nom" test -f .env || return 0
  comm -23 \
    <(en_site "$nom" git show "$version:.env.example" 2>/dev/null | sed -n 's/^\([A-Z][A-Z0-9_]*\)=.*/\1/p' | sort -u) \
    <(en_site "$nom" sed -n 's/^\([A-Z][A-Z0-9_]*\)=.*/\1/p' .env | sort -u) | paste -sd' ' -
}

verifier_reponse() {
  local code
  code=$(curl -s -o /dev/null -w '%{http_code}' --max-time 30 -H "Host: $1.$WEB_DOMAIN" "http://localhost$2") || true
  echo "http://$1.$WEB_DOMAIN$2 -> $code"
  [[ "$code" =~ ^(2..|3..|401|403)$ ]]
}

# deployer <nom> <verifier 0|1> <force 0|1> <version voulue ou vide>
deployer() {
  local nom="$1" verifier="$2" force="$3" vers="$4"
  local modifs branche cible nouveautes migrations manquantes laravel=0 cmd
  D_NOM="$nom"; D_AVANT=""; D_SAUVEGARDE=""; D_MAINTENANCE=0

  en_site "$nom" test -d .git || die "aucun dépôt git pour '$nom'"
  modifs=$(en_site "$nom" git status --porcelain --untracked-files=no) || die "lecture du dépôt impossible"
  if [[ -n "$modifs" ]]; then
    rouge "$modifs"; die "fichiers modifiés sur le serveur : rien n'a été changé. Annule ou reporte ces modifications dans le dépôt."
  fi
  branche=$(en_site "$nom" git symbolic-ref --short -q HEAD) || die "le dépôt n'est sur aucune branche"
  en_site "$nom" git fetch -q origin "$branche" || die "GitHub inaccessible : rien n'a été changé"
  D_AVANT=$(en_site "$nom" git rev-parse HEAD)
  if [[ -n "$vers" ]]; then
    [[ "$vers" =~ ^[A-Za-z0-9][A-Za-z0-9._/-]*$ ]] || die "version invalide : '$vers'"
    cible=$(en_site "$nom" git rev-parse --verify -q "$vers^{commit}") || die "version introuvable : $vers"
  else
    cible=$(en_site "$nom" git rev-parse "origin/$branche")
    en_site "$nom" git merge-base --is-ancestor "$D_AVANT" "$cible" \
      || die "le serveur a des commits absents de GitHub : rien n'a été changé"
  fi
  lire_recette "$nom" "$cible"

  echo "Version actuelle : $(en_site "$nom" git log -1 --format='%h %s (%cs)' "$D_AVANT")"
  if [[ "$cible" != "$D_AVANT" ]]; then
    echo "Version visée    : $(en_site "$nom" git log -1 --format='%h %s (%cs)' "$cible")"
    nouveautes=$(en_site "$nom" git log --format='  %h %s' -n 30 "$D_AVANT..$cible")
    [[ -z "$nouveautes" ]] || printf 'Nouveautés (30 max) :\n%s\n' "$nouveautes"
    migrations=$(en_site "$nom" git diff --name-only --diff-filter=A "$D_AVANT" "$cible" -- database/migrations)
    [[ -z "$migrations" ]] || printf 'Modifications de la base :\n%s\n' "$migrations"
  fi
  manquantes=$(variables_manquantes "$nom" "$cible") || true
  [[ -z "$manquantes" ]] || rouge "À vérifier, variables absentes du .env : $manquantes"

  if (( verifier )); then
    if [[ "$cible" == "$D_AVANT" ]]; then vert "Déjà à jour"; else info "Vérification seule : rien n'a été changé"; fi
    return 0
  fi
  if [[ "$cible" == "$D_AVANT" ]] && (( ! force )); then vert "Déjà à jour"; return 0; fi

  mkdir -p "$HOME/.local/state/hostkit"
  D_JOURNAL="$HOME/.local/state/hostkit/deploy-$nom-$(date +%Y%m%d-%H%M%S).log"
  ( umask 077; : > "$D_JOURNAL" )

  # 1. Sauvegarde, puis maintenance
  if a_sauvegarder "$nom"; then
    info "Sauvegarde des données"
    sauvegarder "$nom" || die "sauvegarde impossible : rien n'a été changé"
    D_SAUVEGARDE="$S_FICHIER"
  fi
  if en_site "$nom" test -f artisan; then
    laravel=1
    if en_site "$nom" test -f vendor/autoload.php; then
      etape "Mise en maintenance" en_site "$nom" php artisan down --retry=60
      D_MAINTENANCE=1
    fi
  fi

  # 2. Code et dépendances
  etape "Code : ${cible:0:10}" en_site "$nom" git reset -q --hard "$cible"
  if en_site "$nom" test -f composer.json; then
    # Un cache de configuration de l'ancienne version peut empêcher la nouvelle de démarrer
    etape "Nettoyage des caches" en_site "$nom" bash -c 'rm -f bootstrap/cache/*.php'
    etape "Dépendances PHP" en_site "$nom" bash -c \
      'php "$(command -v composer)" install --no-dev --optimize-autoloader --no-interaction --no-progress'
  fi
  if [[ "$R_FRONT" == "oui" ]] && en_site "$nom" test -f package-lock.json \
      && [[ -n "$(en_site "$nom" jq -r '.scripts.build // empty' package.json 2>/dev/null)" ]]; then
    etape "Dépendances du front" en_site "$nom" npm ci --no-audit --no-fund
    etape "Compilation du front" en_site "$nom" npm run build
  fi

  # 3. Base et caches
  if (( laravel )); then
    if en_site "$nom" grep -qE '^APP_KEY=[[:space:]]*$' .env 2>/dev/null; then
      etape "Clé de l'application" en_site "$nom" php artisan key:generate --force
    fi
    etape "Migrations de la base" en_site "$nom" php artisan migrate --force
  fi
  if [[ "$(conf_get "$nom" PREMIERE_FOIS)" == "attente" ]]; then
    for cmd in "${R_PREMIERE[@]}"; do etape "Première installation : $cmd" en_site "$nom" bash -c "$cmd"; done
    conf_set "$nom" PREMIERE_FOIS faite
  fi
  for cmd in "${R_APRES[@]}"; do etape "Particularité : $cmd" en_site "$nom" bash -c "$cmd"; done
  if (( laravel )); then
    en_site "$nom" test -e public/storage || etape "Lien public/storage" en_site "$nom" php artisan storage:link
    etape "Caches Laravel" en_site "$nom" php artisan optimize
    # Le worker finit sa tâche en cours, puis redémarre avec le nouveau code
    etape "Redémarrage des files d'attente" en_site "$nom" php artisan queue:restart
  fi
  redemarrer_programmes "$nom"

  # 4. Réouverture et contrôle
  if (( laravel )); then
    etape "Fin de la maintenance" en_site "$nom" php artisan up
    D_MAINTENANCE=0
  fi
  if [[ "$(conf_get "$nom" WEB)" == "on" ]]; then
    etape "Contrôle de la page $R_VERIFIER" verifier_reponse "$nom" "$R_VERIFIER"
  fi
  vert "'$nom' est à jour (${cible:0:10})"
  # Fichiers déclarés pour la première fois : ne pas attendre la nuit
  if [[ -n "$(chemins_presents "$nom")" ]] && ! sudo test -d "$SAUVEGARDES_FICHIERS/$nom"; then
    sauvegarder_fichiers "$nom" || true
  fi
  signaler_taches "$nom"
  signaler_donnees "$nom"
}

cmd_deploy() {
  local nom="" verifier=0 force=0 vers=""
  while (( $# )); do
    case "$1" in
      --verifier) verifier=1; shift ;;
      --force)    force=1; shift ;;
      --vers)     vers="${2:-}"; [[ -n "$vers" ]] || die "--vers attend un commit"; shift 2 ;;
      -*)         die "option inconnue : $1" ;;
      *)          [[ -z "$nom" ]] || die "un seul nom de site attendu"; nom="$1"; shift ;;
    esac
  done
  prerequis; exiger_site "$nom"; verrou
  deployer "$nom" "$verifier" "$force" "$vers"
  # Reconstruction interrompue puis terminée ici : la reprendre plus tard écraserait des données vivantes
  if (( ! verifier )) && [[ -n "$(conf_get "$nom" RECONSTRUCTION)" ]]; then conf_set "$nom" RECONSTRUCTION ""; fi
}

# Commande Laravel ponctuelle, sous le compte et avec le PHP du site
cmd_artisan() {
  local nom="${1:-}"; shift || true
  prerequis; exiger_site "$nom"
  en_site "$nom" test -f artisan || die "'$nom' n'est pas un site Laravel"
  (( $# )) || die "indique la commande, ex. : hostkit artisan $nom migrate:status"
  en_site "$nom" php artisan "$@"
}

# ------------------------------------------------------- tâches de fond --
fichier_programmes() { printf '/etc/supervisor/conf.d/hostkit-%s.conf' "$1"; }

# Tâches installées, telles que 'hostkit workers' les attend (une par ligne)
taches_installees() {
  local nom="$1" f nombre; f=$(fichier_programmes "$nom")
  [[ -f "$f" ]] || return 0
  nombre=$(sed -nE "/^\[program:$nom-worker\]\$/,/^numprocs=/s/^numprocs=([0-9]+)\$/\1/p" "$f")
  sed -nE "s/^\[program:$nom-(scheduler|worker|reverb)\]\$/\1/p" "$f" \
    | if (( ${nombre:-1} > 1 )); then sed "s/^worker\$/worker:$nombre/"; else cat; fi
  sed -nE "/^\[program:$nom\]\$/,/^command=/s#^command=[^ ]+ $(dossier_projet "$nom")/(.+)\$#demon:\1#p" "$f"
}

# Ligne TACHES= du .hostkit en service ; vide si le projet ne déclare rien
taches_declarees() {
  en_site "$1" git show HEAD:.hostkit 2>/dev/null | tr -d '\r' | sed -n 's/^TACHES=//p' | tail -n 1
}

# Tâches dont un site a besoin (une par ligne) : celles qu'il déclare, sinon celles qu'on devine
taches_utiles() {
  local nom="$1" sortie dossier; dossier=$(dossier_projet "$nom")
  if tester "$nom" -d "$dossier/.git"; then
    sortie=$(taches_declarees "$nom") || sortie=""
    if [[ -n "$sortie" ]]; then
      if [[ "$sortie" != "aucune" ]] && valider_taches "$sortie"; then tr -s ' ' '\n' <<< "$sortie"; fi
      return 0
    fi
  fi
  tester "$nom" -f "$dossier/vendor/autoload.php" || return 0
  tester "$nom" -f "$dossier/artisan" || return 0
  # Planificateur : Laravel liste lui-même ses tâches planifiées
  sortie=$(en_site "$nom" php artisan schedule:list 2>/dev/null) || sortie=""
  if grep -q 'Next Due' <<< "$sortie"; then echo scheduler; fi
  # Worker : le code met du travail en file d'attente, et la file n'est pas traitée sur-le-champ
  if en_site "$nom" grep -rqE --include='*.php' \
      '(implements|,)[^{;]*\bShouldQueue\b|Mail::.*->(queue|later)\(|dispatch\((static )?(function|fn)\b' app routes 2>/dev/null; then
    sortie=$(en_site "$nom" php artisan config:show queue.default 2>/dev/null) || sortie=""
    if ! grep -qE 'queue\.default.*\b(sync|null)\b' <<< "$sortie"; then echo worker; fi
  fi
  # Reverb : temps réel servi par le site lui-même
  sortie=$(en_site "$nom" php artisan config:show broadcasting.default 2>/dev/null) || sortie=""
  if grep -qE 'broadcasting\.default.*\breverb\b' <<< "$sortie"; then echo reverb; fi
}

# taches_absentes <tâches installées> : parmi les tâches lues sur l'entrée standard, celles qui manquent.
# Le serveur peut lancer plus de workers que le projet n'en demande, pas moins.
taches_absentes() {
  local installees="$1" t present
  present=$(grep '^worker' <<< "$installees") || present=""
  if [[ -n "$present" ]]; then present=$(nombre_workers "$present" || echo 1); fi
  while IFS= read -r t; do
    case "$t" in
      "") ;;
      worker*) if (( $(nombre_workers "$t") > ${present:-0} )); then echo "$t"; fi ;;
      *) grep -qxF -e "$t" <<< "$installees" || echo "$t" ;;
    esac
  done
}

# Signale les tâches de fond manquantes. Ne les lance jamais : pendant une migration, elles
# tourneraient en double avec celles de l'ancien serveur.
signaler_taches() {
  local nom="$1" installees manquantes
  installees=$(taches_installees "$nom")
  manquantes=$(taches_utiles "$nom" | taches_absentes "$installees")
  [[ -n "$manquantes" ]] || return 0
  # Plus de workers qu'aujourd'hui : le nouveau nombre remplace l'ancien
  if grep -q '^worker' <<< "$manquantes"; then installees=$(sed '/^worker/d' <<< "$installees"); fi
  rouge "Tâches de fond à lancer, le site en a besoin : $(paste -sd' ' <<< "$manquantes")"
  if grep -qx reverb <<< "$manquantes" && [[ -z "$(conf_get "$nom" WEB_WS_PROXY)" ]]; then
    echo "  hostkit web $nom --ws-proxy <port libre>"
  fi
  echo "  hostkit workers $nom $(printf '%s\n%s\n' "$installees" "$manquantes" | sed '/^$/d' | paste -sd' ')"
}

# Reverb et démons gardent l'ancien code en mémoire. Les workers sont gérés par queue:restart,
# et le planificateur lance un nouveau processus chaque minute.
redemarrer_programmes() {
  local nom="$1" f p
  f=$(fichier_programmes "$nom")
  [[ -f "$f" ]] || return 0
  while IFS= read -r p; do
    case "$p" in *-worker|*-scheduler) continue ;; esac
    etape "Redémarrage de $p" sudo supervisorctl restart "$p:*"
  done < <(sed -n 's/^\[program:\(.*\)\]$/\1/p' "$f")
}

cmd_workers() {
  local nom="${1:-}"; shift || true
  valider_nom "$nom"; prerequis; verrou
  installer_taches "$nom" "$@"
}

# installer_taches <nom> <tâche>...
installer_taches() {
  local nom="$1" t tmp f dossier compte php port modele journal script nombre workers=0; shift
  (( $# )) || die "indique les tâches : scheduler, worker ou worker:<nombre>, reverb, demon:<script.php>, ou - pour tout retirer"
  f=$(fichier_programmes "$nom"); dossier=$(dossier_projet "$nom")
  if [[ "$1" == "-" ]]; then
    sudo rm -f "$f"; sudo supervisorctl update >/dev/null; vert "Tâches de fond de '$nom' retirées"; return 0
  fi
  if est_site "$nom"; then exiger_site "$nom"; compte=$(compte_site "$nom"); php=$(php_site "$nom")
  else compte="$ADMIN_USER"; php="$PHP_VERSION"; fi
  tester "$nom" -d "$dossier" || die "projet '$nom' introuvable"
  if grep -lE "^\[program:$nom(-(scheduler|worker|reverb))?\]" /etc/supervisor/conf.d/*.conf 2>/dev/null | grep -vxF "$f"; then
    die "des tâches de '$nom' existent déjà dans le fichier ci-dessus : retire-le d'abord"
  fi
  port=$(conf_get "$nom" WEB_WS_PROXY)
  tmp=$(mktemp)
  echo "; Généré par 'hostkit workers $nom' : ne pas modifier à la main" > "$tmp"
  for t in "$@"; do
    script=""; nombre=1
    case "$t" in
      scheduler) modele="laravel-scheduler" ;;
      worker*) nombre=$(nombre_workers "$t") || die "nombre de workers invalide : '$t' (worker, ou worker:2 à worker:$WORKERS_MAX)"
               (( workers == 0 )) || die "indique une seule fois les workers, avec leur nombre : worker:2"
               workers=$nombre; t="worker"; modele="laravel-worker" ;;
      reverb) modele="laravel-reverb"; [[ -n "$port" ]] || die "fixe d'abord le port : hostkit web $nom --ws-proxy <port>" ;;
      demon:*) modele="demon-php"; script="${t#demon:}"; valider_root "$script"
               tester "$nom" -f "$dossier/$script" || die "script introuvable : $script" ;;
      *) die "tâche inconnue : $t" ;;
    esac
    # En prod, supervisor (root) n'écrit jamais dans un dossier contrôlé par le site
    if [[ -n "$script" ]]; then journal="/var/log/supervisor/$nom.log"
    elif est_site "$nom"; then journal="/var/log/supervisor/$nom-$t.log"
    else journal="$dossier/storage/logs/$t.log"; fi
    rendre "supervisor/$modele.conf" NOM="$nom" DOSSIER="$dossier" UTILISATEUR="$compte" PHP_VERSION="$php" \
      PORT="$port" SCRIPT="$script" JOURNAL="$journal" NOMBRE="$nombre" ARRET_MAX=30000 >> "$tmp" || die "modèle $modele invalide"
    echo >> "$tmp"
  done
  if [[ -f "$f" ]] && grep -q "^\[program:$nom-worker\]" "$f" && ! cmp -s "$tmp" "$f"; then
    info "Un worker occupé finit d'abord sa tâche : cela peut être long, laisse la commande se terminer"
  fi
  sudo install -m 644 "$tmp" "$f"; rm -f "$tmp"
  sudo supervisorctl reread >/dev/null || die "configuration supervisor invalide : $f"
  sudo supervisorctl update >/dev/null
  vert "Tâches de fond de '$nom' : $*"
  if (( workers > 1 )); then
    info "Avec plusieurs workers, le réglage retry_after du projet (config/queue.php) doit dépasser la durée"
    info "de sa tâche la plus longue. Sinon, une tâche en cours peut être lancée une deuxième fois."
  fi
}

# -------------------------------------------------------------- sauvegardes --
# Un site de prod a toujours au moins sa fiche et son .env à sauvegarder
a_sauvegarder() {
  [[ -n "$(conf_get "$1" DB)" || -n "$(chemins_declares "$1" 2>/dev/null)" ]] \
    || { est_site "$1" && tester "$1" -d "$(dossier_projet "$1")/.git"; }
}

# Ce qu'il faut pour réinstaller un projet ailleurs. Aucun mot de passe.
fiche_projet() {
  local nom="$1" depot cle
  depot=$(conf_get "$nom" GIT)
  [[ -n "$depot" ]] || depot=$(lien_depot "$(git -C "$(dossier_projet "$nom")" remote get-url origin 2>/dev/null || true)")
  printf 'PROFIL=%s\nGIT=%s\n' "$PROFIL" "$depot"
  for cle in PHP DB WEB WEB_ROOT WEB_ALIASES WEB_WS_PROXY TUNNEL; do printf '%s=%s\n' "$cle" "$(conf_get "$nom" "$cle")"; done
  printf 'TACHES=%s\nVERSION=%s\n' "$(taches_installees "$nom" | paste -sd' ')" \
    "$(en_site "$nom" git rev-parse HEAD 2>/dev/null || true)"
}

# sauvegarder <nom> : base compressée, .env et fichiers déclarés, lisibles par root seulement
sauvegarder() {
  local nom="$1" base dossier env date; date=$(date +%Y%m%d-%H%M%S)
  # Deux sauvegardes dans la même seconde auraient le même nom
  while copie_locale "$nom" "$date"; do sleep 1; date=$(date +%Y%m%d-%H%M%S); done
  # shellcheck disable=SC2034  # lu par hostkit restaurer
  S_DATE="$date"
  a_sauvegarder "$nom" || { rouge "'$nom' n'a ni base ni fichiers à sauvegarder"; return 1; }
  base=$(conf_get "$nom" DB); dossier="$SAUVEGARDES_BASES/$nom"
  S_FICHIER="$dossier/$date.sql.gz"
  sudo install -d -m 700 "$dossier" || return 1
  if [[ -z "$base" ]]; then S_FICHIER=""
  elif ! sudo mariadb-dump --single-transaction --routines --triggers "$base" | gzip \
      | sudo install -m 600 /dev/stdin "$S_FICHIER.partiel"; then
    sudo rm -f "$S_FICHIER.partiel"; rouge "Sauvegarde de '$base' impossible"; return 1
  fi
  if [[ -n "$S_FICHIER" ]]; then
    sudo mv "$S_FICHIER.partiel" "$S_FICHIER" || return 1
    info "Sauvegarde : $S_FICHIER"
  fi
  env="$(dossier_projet "$nom")/.env"
  if tester "$nom" -f "$env"; then
    sudo install -m 600 "$env" "$dossier/$date.env" || return 1
  fi
  fiche_projet "$nom" | ecrire_root 600 "$dossier/$date.fiche" || return 1
  sudo find "$dossier" -type f -mtime "+$SAUVEGARDE_JOURS" -delete || return 1
  sauvegarder_fichiers "$nom" "$date"
}

# Sauvegarde locale, puis copie vers les destinations du projet
cmd_sauvegarde() {
  local f nom echecs=0
  prerequis
  if [[ "${1:-}" != "--tous" ]]; then
    valider_nom "${1:-}"
    sauvegarder "$1" && envoyer "$1"
    return
  fi
  shopt -s nullglob
  for f in "$CONF_DIR"/*.env; do
    nom=$(basename "$f" .env)
    [[ "$nom" != _* ]] || continue
    a_sauvegarder "$nom" || continue
    # En dev, seulement les projets qui ont une destination
    if [[ "$PROFIL" != "prod" && -z "$(dest_du_site "$nom")" ]]; then continue; fi
    { sauvegarder "$nom" && envoyer "$nom"; } || echecs=$((echecs + 1))
  done
  entretenir_destinations || echecs=$((echecs + 1))
  (( echecs == 0 )) || die "$echecs sauvegarde(s) en échec"
}

# -------------------------------------------------------------- new / remove --
# new_site <nom> <url git> <php> <web 0|1> <base 0|1> <racine web> <alias>
new_site() {
  local nom="$1" url="$2" php="$3" web="$4" db="$5" root="$6" aliases="$7"
  (( ${#nom} <= 28 )) || die "nom trop long pour un site de prod (28 caractères max)"
  [[ -n "$url" ]] || url=$(conf_get "$nom" GIT)
  [[ -n "$url" ]] || die "en prod, un site vient d'un dépôt : ajoute --git https://github.com/..."
  php="${php:-$(php_site "$nom")}"
  [[ "$php" =~ ^[0-9]+\.[0-9]+$ ]] || die "version de PHP invalide : '$php' (ex. 8.5)"
  command -v "php-fpm$php" >/dev/null || die "PHP $php n'est pas installé"

  creer_compte "$nom"
  conf_set "$nom" GIT "$url"
  cloner_site "$nom" "$url"
  installer_pool "$nom" "$php"
  if (( db )); then creer_base_site "$nom"; fi
  if (( web )); then do_web "$nom" "$root" "$aliases"; fi
  creer_env "$nom"
  info "Première mise en service"
  deployer "$nom" 0 1 ""
}

status_site() {
  local nom="$1" f; prerequis; exiger_site "$nom"
  echo "Version : $(en_site "$nom" git log -1 --format='%h %s (%cs)' 2>/dev/null || echo 'aucun code')"
  echo "PHP     : $(php_site "$nom"), socket $(socket_projet "$nom")"
  echo "Base    : $(conf_get "$nom" DB)"
  if site_actif "$nom"; then echo "Réponse : $(verifier_reponse "$nom" / || true)"; else echo "Réponse : site Apache désactivé"; fi
  f=$(fichier_programmes "$nom")
  if [[ -f "$f" ]]; then sudo supervisorctl status | grep -E "^$nom(-(scheduler|worker|reverb))?[: ]" || true; fi
  signaler_taches "$nom"
  signaler_donnees "$nom"
}

logs_site() {
  local nom="$1" f; prerequis; exiger_site "$nom"
  f="/var/log/apache2/$nom-error.log"
  echo "--- $f"; sudo tail -n 30 "$f" 2>/dev/null || echo "(vide)"
  if en_site "$nom" test -f storage/logs/laravel.log; then
    echo; echo "--- storage/logs/laravel.log"; en_site "$nom" tail -n 40 storage/logs/laravel.log
  fi
}

remove_site() {
  local nom="$1" p v base
  sudo rm -f "$(fichier_programmes "$nom")"
  sudo supervisorctl update >/dev/null || true
  if [[ -f "$(site_fichier "$nom")" ]]; then
    do_web_off "$nom"
    sudo rm -f "$(site_fichier "$nom")"
  fi
  for p in /etc/php/*/fpm/pool.d/"hostkit-$nom.conf"; do
    [[ -f "$p" ]] || continue
    v="${p#/etc/php/}"; v="${v%%/*}"
    sudo rm -f "$p"
    sudo systemctl reload "php$v-fpm"
  done
  base=$(conf_get "$nom" DB)
  rm -f "$(conf_file "$nom")"
  vert "Site '$nom' arrêté et désactivé."
  info "Conservés : le compte $(compte_site "$nom"), $(racine_site "$nom")${base:+, la base '$base'} et les sauvegardes."
}
