# shellcheck shell=bash
# Fonctions partagées par bin/hostkit, install.sh et les tests. À charger avec 'source'.
# Le script appelant définit HOSTKIT_DIR (racine du dépôt ou de /opt/hostkit).

HOSTKIT_CONF="${HOSTKIT_CONF:-/etc/hostkit/hostkit.conf}"
MODELES_DIR="$HOSTKIT_DIR/templates"

# ---------------------------------------------------------------- affichage --
rouge() { printf '\e[31m%s\e[0m\n' "$*" >&2; }
vert()  { printf '\e[32m%s\e[0m\n' "$*"; }
info()  { printf '→ %s\n' "$*"; }
die()   { rouge "Erreur : $*"; exit 1; }

# ecrire_root <mode> <destination> : écrit l'entrée standard dans un fichier de root, d'un seul coup.
# Pas de 'install /dev/stdin' : sur Ubuntu 26.04, il échoue si le fichier existe déjà.
ecrire_root() {
  # shellcheck disable=SC2016
  sudo sh -c 'umask 077; t=$(mktemp "$2.XXXXXX") || exit 1
    if cat > "$t" && chmod "$1" "$t" && mv "$t" "$2"; then exit 0; fi
    rm -f "$t"; exit 1' sh "$1" "$2"
}

# ------------------------------------------------------------ configuration --
# Valeurs par défaut, puis fichier de configuration, puis valeurs déduites.
# Ces variables sont utilisées par les scripts appelants.
# shellcheck disable=SC2034
charger_config() {
  local projets_env="${PROJETS_DIR:-}"   # la variable d'environnement reste prioritaire
  PROFIL="dev"
  ADMIN_USER="$(id -un)"
  PROJETS_DIR=""
  PROTEGES="mgmt"
  WEB_DOMAIN="dev.local"
  PHP_VERSION="8.5"
  PHP_SOCK=""
  WWW_DIR="/srv/www"
  SAUVEGARDE_JOURS="14"
  RESEAU_LOCAL=""
  CF_ZONE=""
  CF_SUFFIX=""
  CF_POLICY="dev-acces"
  CF_TUNNEL_NAME="vm-dev"
  CF_APP_PREFIX="dev - "
  # shellcheck disable=SC1090
  if [[ -f "$HOSTKIT_CONF" ]]; then source "$HOSTKIT_CONF"; fi
  PROJETS_DIR="${projets_env:-$PROJETS_DIR}"
  deduire_config
}

deduire_config() {
  ADMIN_HOME=$(getent passwd "$ADMIN_USER" | cut -d: -f6) || true
  ADMIN_HOME="${ADMIN_HOME:-/home/$ADMIN_USER}"
  PROJETS_DIR="${PROJETS_DIR:-$ADMIN_HOME/projets}"
  PHP_SOCK="${PHP_SOCK:-/run/php/php$PHP_VERSION-fpm-$ADMIN_USER.sock}"
}

# ------------------------------------------------------------------ modèles --
# rendre <modèle> [CLE=valeur]... : affiche le modèle, chaque @@CLE@@ remplacé.
# Une ligne réduite à un @@CLE@@ dont la valeur est vide disparaît.
# Échoue s'il reste un paramètre non renseigné.
rendre() {
  local fichier="$MODELES_DIR/$1" contenu paire cle valeur; shift
  [[ -f "$fichier" ]] || { rouge "modèle introuvable : $fichier"; return 1; }
  contenu=$(<"$fichier")$'\n'
  for paire in "$@"; do
    cle="${paire%%=*}"; valeur="${paire#*=}"
    if [[ -z "$valeur" ]]; then contenu="${contenu//$'\n'"@@$cle@@"$'\n'/$'\n'}"; fi
    contenu="${contenu//"@@$cle@@"/"$valeur"}"
  done
  if [[ "$contenu" =~ @@[A-Z_]+@@ ]]; then
    rouge "paramètre ${BASH_REMATCH[0]} non renseigné dans $fichier"; return 1
  fi
  printf '%s' "$contenu"
}

# rendre_vhost <nom> <docroot> <alias séparés par des virgules> <port websocket>
rendre_vhost() {
  local nom="$1" docroot="$2" aliases="$3" ws_port="$4" ligne_alias="" bloc_ws=""
  local options="-Indexes +FollowSymLinks" surcharge="All"
  if [[ "$PROFIL" == "prod" ]]; then
    # Un site ne doit pas pouvoir servir les fichiers d'un autre par un lien symbolique
    options="-Indexes -FollowSymLinks +SymLinksIfOwnerMatch"
    surcharge="AuthConfig FileInfo Indexes Limit Options=Indexes,MultiViews,SymLinksIfOwnerMatch"
  fi
  [[ -z "$aliases" ]] || ligne_alias="    ServerAlias ${aliases//,/ }"
  if [[ -n "$ws_port" ]]; then
    bloc_ws=$(rendre apache/vhost-websocket.conf PORT="$ws_port") || return 1
    bloc_ws+=$'\n'
  fi
  rendre apache/vhost.conf NOM="$nom" DOMAINE="$WEB_DOMAIN" DOCROOT="$docroot" \
    OPTIONS="$options" SURCHARGE="$surcharge" PHP_SOCK="$PHP_SOCK" LIGNE_ALIAS="$ligne_alias" BLOC_WS="$bloc_ws"
}

# rendre_service_rc <chemin de claude-rc-loop>
rendre_service_rc() {
  rendre systemd/claude-rc@.service UTILISATEUR="$ADMIN_USER" HOME="$ADMIN_HOME" \
    PROJETS_DIR="$PROJETS_DIR" BOUCLE="$1"
}

rendre_pool() {
  rendre php-fpm/pool.conf POOL="$ADMIN_USER" UTILISATEUR="$ADMIN_USER" SOCKET="$PHP_SOCK"
}

# ------------------------------------------------- confiance dans le dossier --
# Répond à la question de confiance si elle est affichée dans la fenêtre tmux.
# Code 0 si une réponse a été envoyée, 1 si la question n'est pas affichée.
repondre_confiance() {
  local nom="$1" contenu="$2"
  # Menu (versions récentes) : « No, exit » est présélectionné, « Yes » est dessous
  if grep -q 'Yes, I trust this folder' <<<"$contenu"; then
    if grep -qE '❯[[:space:]]*([0-9]+\.[[:space:]]*)?Yes, I trust this folder' <<<"$contenu"; then
      info "Confiance dans le dossier : 'Yes' déjà sélectionné, Entrée"
    else
      info "Confiance dans le dossier : sélection de 'Yes, I trust this folder'"
      tmux -L "$nom" send-keys -t "$nom" Down
      sleep 0.5
    fi
    tmux -L "$nom" send-keys -t "$nom" Enter
    return 0
  fi
  # Question texte (anciennes versions)
  if grep -qiE 'Trust .*\[y/N\]' <<<"$contenu"; then
    info "Confiance dans le dossier : réponse 'y'"
    tmux -L "$nom" send-keys -t "$nom" y Enter
    return 0
  fi
  return 1
}
