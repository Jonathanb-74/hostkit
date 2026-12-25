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

cp -r "$HOSTKIT_DIR/page" "$t/page"

{
  echo "ServerRoot $t"
  echo "PidFile $t/pid"
  echo "Listen 127.0.0.1:$port"
  echo "ServerName localhost"
  echo "ErrorLog $t/erreurs.log"
  for m in mpm_event authz_core authz_host alias dir mime proxy proxy_fcgi rewrite headers setenvif; do
    echo "LoadModule ${m}_module /usr/lib/apache2/modules/mod_$m.so"
  done
  echo "TypesConfig /etc/mime.types"
  echo "DirectoryIndex index.html"
  grep -h '^LogFormat .* combined$' /etc/apache2/apache2.conf
  { rendre_vhost blog "$t/site" "" ""
    rendre apache/vhost-page.conf NOM=etat.test LIGNE_ALIAS="" DOSSIER="$t/page" SOCKET="$t/absent.sock"
  } | sed "s/<VirtualHost \*:80>/<VirtualHost *:$port>/"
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

# Journal : adresse du visiteur derrière le tunnel, une seule ligne par requête
curl -s -o /dev/null -H "Host: blog.$WEB_DOMAIN" -H 'CF-Connecting-IP: 203.0.113.7' "http://127.0.0.1:$port/par-tunnel"
curl -s -o /dev/null -H "Host: blog.$WEB_DOMAIN" "http://127.0.0.1:$port/en-direct"
sleep 0.3
journal() { grep "$1" "$t/blog-access.log" | cut -d' ' -f1; }
if [[ "$(journal /par-tunnel)" == 203.0.113.7 ]]; then echo "ok     journal : adresse du visiteur"; else echo "ÉCHEC  journal par le tunnel"; echecs=1; fi
if [[ "$(journal /en-direct)" == 127.0.0.1 ]]; then echo "ok     journal : accès direct"; else echo "ÉCHEC  journal en direct"; echecs=1; fi

# En-tête envoyé depuis une autre adresse que la boucle locale : ignoré
ip=$(hostname -I | cut -d' ' -f1)
sed -i "s/^Listen .*/Listen $port/" "$t/apache.conf"
kill "$(<"$t/pid")"; sleep 1
APACHE_LOG_DIR="$t" apache2 -f "$t/apache.conf"; sleep 1
curl -s -o /dev/null -H "Host: blog.$WEB_DOMAIN" -H 'CF-Connecting-IP: 203.0.113.8' "http://$ip:$port/usurpe"
sleep 0.3
if [[ "$(journal /usurpe)" == "$ip" ]]; then echo "ok     journal : adresse usurpée ignorée"; else echo "ÉCHEC  adresse usurpée"; echecs=1; fi

# Page d'état : seulement depuis le serveur, et jamais le code source
page() {
  local code; code=$(curl -s -o /dev/null -w '%{http_code}' -H "Host: etat.test" "http://$1:$port$2" || true)
  if [[ "$code" == "$3" ]]; then echo "ok     page d'état : $4"; else echo "ÉCHEC  page d'état : $4 ($code)"; echecs=1; fi
}
page 127.0.0.1 /style.css 200 "ouverte depuis le serveur"
page 127.0.0.1 /index.php 503 "index.php passe par PHP"
page 127.0.0.1 /fonctions.php 403 "code source refusé"
# Le refus depuis le réseau se vérifie depuis une autre machine : ici, tout appel est local
exit "$echecs"
