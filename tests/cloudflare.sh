#!/usr/bin/env bash
# Vérifie la publication avec une fausse API Cloudflare : aucun appel réseau, rien n'est modifié.
# shellcheck disable=SC2034,SC2317,SC2329
set -euo pipefail
HOSTKIT_DIR="$(dirname "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")")"
# shellcheck source=../lib/commun.sh
source "$HOSTKIT_DIR/lib/commun.sh"
command -v jq >/dev/null || die "jq n'est pas installé"
# Fonctions Cloudflare de hostkit, sans exécuter la commande
# shellcheck disable=SC1090
source <(sed -n '/^# -* cloudflare --$/,/^# -* info --$/p' "$HOSTKIT_DIR/bin/hostkit"; grep '^valider_domaine() {' -A3 "$HOSTKIT_DIR/bin/hostkit")

T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
CF_ZONE=exemple.net; CF_SUFFIX=-dev; CF_POLICY=acces; CF_APP_PREFIX=""; CF_TUNNEL_NAME=t; PROFIL=prod

# --- Le système, simulé
prerequis() { :; }; prerequis_web() { :; }; verrou() { :; }; valider_nom() { :; }; tester() { :; }
dossier_projet() { :; }; en_site() { return 1; }; do_web() { :; }
cf_tunnel_ensure() { CF_TUNNEL_ID=ICI; }
est_site() { [[ "$PROFIL" == prod ]]; }
conf_get() { cat "$T/$1.$2" 2>/dev/null || true; }
conf_set() { printf '%s' "$3" > "$T/$1.$2"; }
cf_init() { CF_ZONE_ID=Z1; CF_ACCOUNT_ID=C1; CF_TUNNEL_ID=""; }

# --- L'API, simulée : un fichier par enregistrement DNS et par app Access
cf_api() {
  local h
  case "$1 $2" in
    "GET /zones?name=exemple.fr") echo '{"result":[{"id":"Z2","account":{"id":"C1"}}]}' ;;
    "GET /zones?name=ailleurs.org") echo '{"result":[{"id":"Z3","account":{"id":"C2"}}]}' ;;
    "GET /zones?name="*) echo '{"result":[]}' ;;
    "GET "*"/cfd_tunnel?"*) echo '{"result":[{"id":"ICI"}]}' ;;
    "GET "*/configurations) echo '{"result":{"config":{"ingress":[]}}}' ;;
    "PUT "*/configurations) echo '{}' ;;
    "GET "*"/dns_records?name="*) h="${2##*=}"
      if [[ -f "$T/dns.$h" ]]; then jq -nc --arg c "$(<"$T/dns.$h")" --arg h "$h" '{result:[{id:$h,type:"CNAME",content:$c}]}'
      else echo '{"result":[]}'; fi ;;
    "POST "*/dns_records) echo "${2%/dns_records}" > "$T/zone"; jq -r .content <<<"$3" | tr -d '\n' > "$T/dns.$(jq -r .name <<<"$3")"; echo '{}' ;;
    "DELETE "*/dns_records/*) rm "$T/dns.${2##*/}"; echo '{}' ;;
    "GET "*"/access/apps?domain="*) h="${2##*=}"
      if [[ -f "$T/app.$h" ]]; then jq -nc --arg h "$h" '{result:[{id:$h,domain:$h}]}'; else echo '{"result":[]}'; fi ;;
    "GET "*/access/policies) echo '{"result":[{"id":"P","name":"acces"}]}' ;;
    "POST "*/access/apps) touch "$T/app.$(jq -r .domain <<<"$3")"; echo '{}' ;;
    "DELETE "*/access/apps/*) rm "$T/app.${2##*/}"; echo '{}' ;;
    *) echo "appel imprévu : $1 $2" >&2; return 1 ;;
  esac
}

echecs=0
# verifier <titre> <code attendu> <condition à évaluer ensuite> <commande>...
verifier() {
  local titre="$1" attendu="$2" condition="$3" code=0; shift 3
  ( set -e; "$@" ) > "$T/sortie" 2>&1 || code=$?
  if [[ "$code" == "$attendu" ]] && eval "$condition"; then printf 'ok     %s\n' "$titre"
  else printf 'ÉCHEC  %s (code %s)\n' "$titre" "$code"; cat "$T/sortie"; echecs=1; fi
}
B=blog-dev.exemple.net

verifier "publication protégée par défaut" 0 '[[ -f $T/dns.$B && -f $T/app.$B ]]' cmd_tunnel blog
verifier "passage en public"               0 '[[ -f $T/dns.$B && ! -f $T/app.$B ]]' cmd_tunnel blog --public
verifier "retour en protégé"               0 '[[ -f $T/app.$B ]]' cmd_tunnel blog
verifier "changement de domaine refusé"    1 '[[ -f $T/dns.$B ]]' cmd_tunnel blog --domaine www.exemple.fr
verifier "retrait complet"                 0 '[[ ! -f $T/dns.$B && ! -f $T/app.$B ]]' cmd_tunnel_off blog
verifier "autre domaine du compte"         0 '[[ -f $T/dns.www.exemple.fr && "$(<$T/zone)" == /zones/Z2 ]]' cmd_tunnel blog --public --domaine www.exemple.fr
verifier "autre compte Cloudflare refusé"  1 '[[ ! -f $T/dns.ailleurs.org ]]' cmd_tunnel b2 --domaine ailleurs.org
verifier "domaine inconnu refusé"          1 '[[ ! -f $T/dns.a.inconnu.org ]]' cmd_tunnel b2 --domaine a.inconnu.org

# Un site du même nom publié par un autre serveur ne doit jamais être touché
A=iris-dev.exemple.net; printf 'AUTRE.cfargotunnel.com' > "$T/dns.$A"; touch "$T/app.$A"
intact='[[ "$(<$T/dns.$A)" == AUTRE* && -f $T/app.$A ]]'
verifier "autre serveur : publication refusée" 1 "$intact" cmd_tunnel iris
verifier "autre serveur : public refusé"       1 "$intact" cmd_tunnel iris --public
verifier "autre serveur : retrait sans effet"  0 "$intact" cmd_tunnel_off iris
conf_set iris TUNNEL "$A"
verifier "autre serveur : retrait refusé"      1 "$intact" cmd_tunnel_off iris

PROFIL=dev
verifier "public refusé en dev" 1 '[[ ! -f $T/dns.essai-dev.exemple.net ]]' cmd_tunnel essai --public
exit "$echecs"
