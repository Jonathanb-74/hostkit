#!/usr/bin/env bash
# Vérifie le modèle de vhost dans un Apache temporaire (port 18080, sans toucher à celui du système).
set -euo pipefail
export PATH="$PATH:/usr/sbin"

HOSTKIT_DIR="$(dirname "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")")"
# shellcheck source=../lib/commun.sh
source "$HOSTKIT_DIR/lib/commun.sh"
command -v apache2 >/dev/null || die "Apache n'est pas installé"

HOSTKIT_CONF=/dev/null charger_config
port=18080
t=$(mktemp -d)
trap '[[ ! -f "$t/pid" ]] || kill "$(<"$t/pid")" 2>/dev/null || true; sleep 0.5; rm -rf "$t"' EXIT

mkdir -p "$t/site/.git" "$t/site/.well-known" "$t/site/dossier/.cache"
for f in index.html .env .git/HEAD .well-known/essai dossier/.cache/x fichier.txt; do echo contenu > "$t/site/$f"; done

{
  echo "ServerRoot $t"
  echo "PidFile $t/pid"
  echo "Listen 127.0.0.1:$port"
  echo "ServerName localhost"
  echo "ErrorLog $t/erreurs.log"
  for m in mpm_event authz_core alias dir mime proxy proxy_fcgi rewrite headers; do
    echo "LoadModule ${m}_module /usr/lib/apache2/modules/mod_$m.so"
  done
  echo "TypesConfig /etc/mime.types"
  echo "DirectoryIndex index.html"
  rendre_vhost blog "$t/site" "" "" | sed "s/<VirtualHost \*:80>/<VirtualHost *:$port>/"
} > "$t/apache.conf"

APACHE_LOG_DIR="$t" apache2 -f "$t/apache.conf" || die "Apache temporaire : démarrage impossible"
sleep 1

echecs=0
essai() {
  local code
  code=$(curl -s -o /dev/null -w '%{http_code}' -H "Host: blog.$WEB_DOMAIN" "http://127.0.0.1:$port$1" || true)
  if [[ "$code" == "$2" ]]; then printf 'ok     %s -> %s\n' "$1" "$code"
  else printf 'ÉCHEC  %s : attendu %s, obtenu %s\n' "$1" "$2" "$code"; echecs=1; fi
}
essai / 200
essai /fichier.txt 200
essai /.well-known/essai 200
essai /.env 404
essai /.git/HEAD 404
essai /%2egit/HEAD 404
essai /dossier/.cache/x 404
exit "$echecs"
