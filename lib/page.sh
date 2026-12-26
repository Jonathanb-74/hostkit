# shellcheck shell=bash
# Page web d'état du serveur : affichage seul.
# Chargé par bin/hostkit après lib/prod.sh.
#
# Toutes les 5 minutes, 'hostkit page actualiser' écrit /var/lib/hostkit/etat.json. La page
# (page/index.php) se contente de lire ce fichier, sous un compte à part et sans aucun droit.
# Rien de secret n'y est écrit : ni .env, ni mot de passe, ni contenu de base.

PAGE_COMPTE="hostkit-page"
PAGE_ETAT_DIR="/var/lib/hostkit"
PAGE_SOCK="/run/php/hostkit_page.sock"
# Le tiret bas est interdit dans les noms de projet : aucun conflit possible avec un site.
# 'zz' : ce site ne doit jamais devenir celui qu'Apache sert par défaut.
PAGE_CONF="_page"
PAGE_SITE="zz-hostkit_page"
PAGE_NOM="etat"

page_active() { [[ -e "/etc/apache2/sites-enabled/$PAGE_SITE.conf" ]]; }

# Adresse publique de la page, ou rien
page_lien() {
  local public
  public=$(conf_get "$PAGE_CONF" TUNNEL)
  if [[ -n "$public" ]] && page_active; then echo "https://$public"; fi
}

# Ligne affichée sous 'hostkit list' ; rien si la page n'est pas installée
page_adresse() {
  local public
  page_active || return 0
  public=$(conf_get "$PAGE_CONF" TUNNEL)
  if [[ -n "$public" ]]; then echo "Page d'état : https://$public"
  else echo "Page d'état : http://$PAGE_NOM.$WEB_DOMAIN (depuis ce serveur seulement ; en ligne : hostkit page publier)"; fi
}

# ------------------------------------------------------------------ collecte --
# en_cache <clé> <secondes> <commande>... : garde la sortie des vérifications lentes
en_cache() {
  local f="$HOME/.cache/hostkit/$1" duree="$2" age; shift 2
  if [[ -f "$f" ]]; then
    age=$(( $(date +%s) - $(stat -c %Y "$f") ))
    if (( age >= 0 && age < duree )); then cat "$f"; return 0; fi
  fi
  mkdir -p "$HOME/.cache/hostkit"
  "$@" > "$f.tmp" 2>/dev/null || true
  mv "$f.tmp" "$f"
  cat "$f"
}

# Adresse web du dépôt, sans identifiant éventuel ; rien si ce n'est pas une adresse web
lien_depot() {
  sed -E 's#^git@([^:/]+):#https://\1/#; s#^(https?://)[^/@]*@#\1#; s#\.git$##' <<< "$1" \
    | grep -E '^https?://[A-Za-z0-9./_-]+$' || true
}

# Un nom publié est-il vraiment protégé ? Vérifié de l'extérieur, comme un visiteur non connecté.
acces_public() {
  local rep
  rep=$(curl -s -o /dev/null -w '%{http_code} %{redirect_url}' --max-time 10 "https://$1/") || true
  case "$rep" in
    30?\ https://*.cloudflareaccess.com/*) echo protege ;;
    000*|"") echo injoignable ;;
    *) echo public ;;
  esac
}

paquets_a_mettre_a_jour() { apt list --upgradable 2>/dev/null | grep -c upgradable || true; }   # 0 paquet n'est pas une erreur

# etat_projet <nom> <sortie de supervisorctl status> <sauvegardes en JSON> <copies de fichiers en JSON>
etat_projet() {
  local nom="$1" programmes="$2" sauvegardes="$3" type=projet local_url="" public="" acces="" depot
  local commit="" sujet="" date="" code="" session="" taches='[]' utiles="" manquantes="" oubliees="" declares="" envois='{}' d
  if est_protege "$nom"; then type=gestion; elif est_site "$nom"; then type=site; fi

  if [[ "$type" == site ]]; then depot=$(conf_get "$nom" GIT)
  else depot=$(git -C "$(dossier_projet "$nom")" remote get-url origin 2>/dev/null) || depot=""; fi
  IFS=$'\t' read -r commit date sujet \
    < <(en_site "$nom" timeout 10 git log -1 --format='%h%x09%ct%x09%s' 2>/dev/null) || true

  if site_actif "$nom"; then
    local_url="http://$nom.$WEB_DOMAIN"
    code=$(curl -s -o /dev/null -w '%{http_code}' --max-time 10 -H "Host: $nom.$WEB_DOMAIN" http://localhost/) || true
    public=$(conf_get "$nom" TUNNEL)
    if [[ -n "$public" ]]; then acces=$(en_cache "acces-$public" 600 acces_public "$public"); fi
  fi
  if [[ "$type" != site ]]; then session=$(etat "$nom"); fi

  if [[ "$type" != gestion ]]; then
    taches=$(grep -E "^$nom(-(scheduler|worker|reverb))?[: ]" <<< "$programmes" \
      | awk '{sub(/:.*/, "", $1); print $1 "\t" $2}' \
      | jq -Rnc --arg n "$nom" '[inputs | split("\t") | {nom:(.[0] | ltrimstr($n) | ltrimstr("-") | if . == "" then "demon" else . end), etat:.[1]}]')
    # Refait à chaque nouvelle version, sinon une fois par heure
    utiles=$(en_cache "taches-$nom-${commit:-aucun}" 3600 taches_utiles "$nom" | sed 's/^demon:.*/demon/')
    # Plusieurs workers : 'worker:<nombre>', comme dans .hostkit
    manquantes=$(taches_absentes "$(jq -r 'group_by(.nom)[] | .[0].nom + (if length > 1 then ":\(length)" else "" end)' <<< "$taches")" <<< "$utiles")
  fi

  if [[ "$type" != gestion ]]; then
    declares=$(chemins_presents "$nom")
    oubliees=$(en_cache "oubliees-$nom-${commit:-aucun}" 3600 donnees_oubliees "$nom")
    # { "nas": date du dernier envoi, ou null }
    if a_sauvegarder "$nom"; then
      envois=$(dest_du_site "$nom" | while IFS= read -r d; do
          printf '%s\t%s\n' "$d" "$(cat "$DEST_ETAT/$nom.$d" 2>/dev/null || true)"
        done | jq -Rnc '[inputs | split("\t") | {key:.[0], value:(.[1] | tonumber? // null)}] | from_entries')
    fi
  fi

  jq -nc --arg nom "$nom" --arg type "$type" --arg local "$local_url" --arg public "${public:+https://$public}" \
    --arg acces "$acces" --arg depot "$(lien_depot "$depot")" --arg commit "$commit" --arg sujet "$sujet" \
    --arg date "$date" --arg code "$code" --arg session "$session" --arg php "$(php_site "$nom")" \
    --arg base "$(conf_get "$nom" DB)" --arg manquantes "$manquantes" --arg declares "$declares" --arg oubliees "$oubliees" --argjson copies "$4" --argjson envois "${envois:-{\}}" \
    --argjson taches "$taches" --argjson sauvegardes "$sauvegardes" '
    def lignes: split("\n") | map(select(. != ""));
    def vide: if . == "" then null else . end;
    {nom:$nom, type:$type, local:($local|vide), public:($public|vide), acces:($acces|vide), depot:($depot|vide),
     version:(if $commit == "" then null else {commit:$commit, sujet:$sujet, date:($date|tonumber)} end),
     code:($code|vide), session:($session|vide), php:$php, base:($base|vide), taches:$taches,
     taches_manquantes:($manquantes | lignes), fichiers_declares:($declares | lignes),
     donnees_oubliees:($oubliees | lignes), copies:($copies[$nom] // []), envois:$envois,
     sauvegardes:($sauvegardes[$nom] // [])}'
}

collecter_etat() {
  local d nom noms=() programmes sauvegardes copies dossiers mem disque echecs pannes
  shopt -s nullglob
  dossiers=("$PROJETS_DIR"/*/)
  if [[ "$PROFIL" == "prod" ]]; then dossiers+=("$WWW_DIR"/*/); fi
  for d in "${dossiers[@]}"; do
    nom=$(basename "$d")
    # Un simple dossier jamais déclaré à hostkit n'est pas un projet
    if [[ "$nom" =~ ^[a-z0-9][a-z0-9-]{0,39}$ && -f "$(conf_file "$nom")" ]]; then noms+=("$nom"); fi
  done

  programmes=$(sudo -n supervisorctl status 2>/dev/null) || true
  # { "blog": [{fichier, taille, date}, ...] }, la plus récente d'abord
  sauvegardes=$({ sudo -n find "$SAUVEGARDES_BASES" -mindepth 2 -maxdepth 2 -type f -name '*.sql.gz' -printf '%P\t%s\t%Ts\n' 2>/dev/null || true; } \
    | jq -Rnc '[inputs | split("\t") | {nom:(.[0]|split("/")[0]), taille:(.[1]|tonumber), date:(.[2]|tonumber)}]
               | group_by(.nom) | map({key:.[0].nom, value:(sort_by(-.date) | map(del(.nom)))}) | from_entries')
  # { "blog": [date, ...] }, la plus récente d'abord
  copies=$({ sudo -n find "$SAUVEGARDES_FICHIERS" -mindepth 2 -maxdepth 2 -type d -regextype posix-extended \
      -regex '.*/[0-9]{8}-[0-9]{6}' -printf '%P\n' 2>/dev/null || true; } \
    | while IFS=/ read -r nom d; do printf '%s\t%s\n' "$nom" "$(date -d "${d:0:8} ${d:9:2}:${d:11:2}:${d:13:2}" +%s)"; done \
    | jq -Rnc '[inputs | split("\t") | {nom:.[0], date:(.[1]|tonumber)}]
               | group_by(.nom) | map({key:.[0].nom, value:(map(.date) | sort | reverse)}) | from_entries')
  mem=$(free -b | awk '/^Mem:/ {printf "{\"total\":%s,\"libre\":%s}", $2, $7}')
  disque=$(df -B1 --output=size,avail / | awk 'NR == 2 {printf "{\"total\":%s,\"libre\":%s}", $1, $2}')
  echecs=$(systemctl list-units --failed --plain --no-legend 2>/dev/null | awk '{print $1}')
  pannes=$(jq -Rsc 'split("\n") | map(select(. != ""))' <<< "$echecs")

  # shellcheck disable=SC1091
  # Un projet abîmé ne doit pas empêcher d'afficher les autres
  for nom in "${noms[@]}"; do etat_projet "$nom" "$programmes" "${sauvegardes:-{\}}" "${copies:-{\}}" </dev/null || true; done \
    | jq -sc --argjson sauvegardes "${sauvegardes:-{\}}" --argjson mem "$mem" --argjson disque "$disque" --argjson pannes "$pannes" \
      --arg serveur "$(hostname -s)" --arg profil "$PROFIL" --arg systeme "$(. /etc/os-release && echo "$PRETTY_NAME")" \
      --arg fuseau "$(timedatectl show -p Timezone --value 2>/dev/null)" \
      --argjson demarrage "$(awk '/^btime/ {print $2}' /proc/stat)" --argjson jours "$SAUVEGARDE_JOURS" \
      --argjson paquets "$(en_cache paquets 3600 paquets_a_mettre_a_jour | grep -E '^[0-9]+$' || echo null)" \
      --argjson redemarrer "$([[ -f /var/run/reboot-required ]] && echo true || echo false)" '
      . as $projets
      | {date:(now|floor), serveur:$serveur, profil:$profil, systeme:$systeme, fuseau:$fuseau, demarrage:$demarrage,
         memoire:$mem, disque:$disque, paquets:$paquets, redemarrer:$redemarrer, pannes:$pannes, sauvegarde_jours:$jours,
         projets:$projets,
         anciennes_sauvegardes:($sauvegardes | with_entries(select(.key as $k | $projets | any(.nom == $k) | not)))}'
}

page_actualiser() {
  local tmp="$PAGE_ETAT_DIR/etat.json.tmp"
  [[ -d "$PAGE_ETAT_DIR" ]] || die "la page n'est pas installée (hostkit page)"
  collecter_etat > "$tmp" || die "collecte de l'état impossible"
  [[ -s "$tmp" ]] || die "état vide"
  chmod 640 "$tmp"
  mv "$tmp" "$PAGE_ETAT_DIR/etat.json"
}

# Après une commande qui change quelque chose, sans la faire attendre ni échouer
page_rafraichir() {
  if page_active; then sudo -n systemctl start --no-block hostkit-etat.service 2>/dev/null || true; fi
}

# -------------------------------------------------------------- installation --
# page_vhost <nom public ou vide> : installe le site Apache de la page
page_vhost() {
  local alias="" site="$SITES_DIR/$PAGE_SITE.conf" tmp sortie
  [[ -z "$1" ]] || alias="    ServerAlias $1"
  tmp=$(mktemp)
  rendre apache/vhost-page.conf NOM="$PAGE_NOM.$WEB_DOMAIN" LIGNE_ALIAS="$alias" DOSSIER="$HOSTKIT_DIR/page" \
    SOCKET="$PAGE_SOCK" > "$tmp" || die "modèle de vhost invalide"
  sudo install -m 644 "$tmp" "$site"; rm -f "$tmp"
  sudo a2ensite -q "$PAGE_SITE" >/dev/null
  if ! sortie=$(sudo apache2ctl configtest 2>&1); then
    sudo a2dissite -q "$PAGE_SITE" >/dev/null || true
    rouge "$sortie"; die "configuration Apache invalide, page désactivée"
  fi
  sudo systemctl reload apache2
}

page_activer() {
  local pool="/etc/php/$PHP_VERSION/fpm/pool.d/hostkit_page.conf" u sortie
  [[ -d "$HOSTKIT_DIR/page" ]] || die "fichiers de la page absents : relance install.sh"
  [[ ! -e "$(site_fichier "$PAGE_NOM")" ]] || die "un projet s'appelle déjà '$PAGE_NOM'"
  command -v jq >/dev/null || die "jq n'est pas installé"

  # Compte sans aucun droit : il lit le fichier d'état, et rien d'autre
  id "$PAGE_COMPTE" >/dev/null 2>&1 \
    || sudo useradd --system --user-group --no-create-home --home-dir /nonexistent --shell /usr/sbin/nologin "$PAGE_COMPTE"
  sudo install -d -m 2750 -o "$ADMIN_USER" -g "$PAGE_COMPTE" "$PAGE_ETAT_DIR"

  rendre php-fpm/pool-page.conf COMPTE="$PAGE_COMPTE" SOCKET="$PAGE_SOCK" DOSSIER="$HOSTKIT_DIR/page" \
    ETAT="$PAGE_ETAT_DIR" | ecrire_root 644 "$pool"
  if ! sortie=$(sudo "php-fpm$PHP_VERSION" -t 2>&1); then
    sudo rm -f "$pool"; rouge "$sortie"; die "configuration PHP-FPM invalide, page non installée"
  fi
  sudo systemctl reload "php$PHP_VERSION-fpm"

  for u in service timer; do
    rendre "systemd/hostkit-etat.$u" UTILISATEUR="$ADMIN_USER" \
      | ecrire_root 644 "/etc/systemd/system/hostkit-etat.$u"
  done
  sudo systemctl daemon-reload
  info "Première collecte"
  sudo systemctl start hostkit-etat.service || die "collecte impossible (journalctl -u hostkit-etat -n 30)"
  sudo systemctl enable --now hostkit-etat.timer >/dev/null 2>&1
  page_vhost "$(conf_get "$PAGE_CONF" TUNNEL)"
  vert "$(page_adresse)"
}

# Toujours derrière la page de connexion : il n'y a pas d'option --public
page_publier() {
  local host
  page_active || die "active d'abord la page : hostkit page"
  cf_init
  host=$(conf_get "$PAGE_CONF" TUNNEL); host="${host:-$(cf_hostname "$PAGE_NOM")}"
  valider_domaine "$host"
  cf_zone_pour "$host"
  cf_tunnel_find
  cf_dns_check "$host"
  conf_set "$PAGE_CONF" TUNNEL "$host"
  page_vhost "$host"
  # Protection avant toute exposition
  cf_access_add "$PAGE_NOM" "$host"
  cf_tunnel_ensure
  cf_ingress add "$host"
  cf_dns_add "$PAGE_NOM" "$host"
  vert "Page publiée : https://$host  (accès limité par la règle '$CF_POLICY', propagation : 1 à 2 min)"
}

page_retirer() {
  local host; host=$(conf_get "$PAGE_CONF" TUNNEL)
  if [[ -z "$host" ]]; then info "La page n'est pas publiée"; return 0; fi
  cf_init
  cf_zone_pour "$host"
  cf_tunnel_find
  if [[ -n "$CF_TUNNEL_ID" ]]; then cf_dns_del "$host"; cf_ingress del "$host"; fi
  cf_access_del "$host"
  conf_set "$PAGE_CONF" TUNNEL ""
  if page_active; then page_vhost ""; fi
  vert "Publication de la page retirée ($host)"
}

page_desactiver() {
  page_retirer
  sudo systemctl disable --now hostkit-etat.timer >/dev/null 2>&1 || true
  if page_active; then sudo a2dissite -q "$PAGE_SITE" >/dev/null; sudo systemctl reload apache2; fi
  sudo rm -f "$SITES_DIR/$PAGE_SITE.conf" /etc/systemd/system/hostkit-etat.{service,timer} "$PAGE_ETAT_DIR/etat.json"
  if [[ -f "/etc/php/$PHP_VERSION/fpm/pool.d/hostkit_page.conf" ]]; then
    sudo rm -f "/etc/php/$PHP_VERSION/fpm/pool.d/hostkit_page.conf"
    sudo systemctl reload "php$PHP_VERSION-fpm"
  fi
  sudo systemctl daemon-reload
  vert "Page d'état désactivée"
}

cmd_page() {
  prerequis
  case "${1:-activer}" in
    activer)    verrou; page_activer ;;
    actualiser) page_actualiser ;;
    publier)    verrou; page_publier ;;
    retirer)    verrou; page_retirer ;;
    desactiver) verrou; page_desactiver ;;
    *) die "action inconnue : $1 (activer, actualiser, publier, retirer, desactiver)" ;;
  esac
}
