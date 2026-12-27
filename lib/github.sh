# shellcheck shell=bash
# Accès à GitHub d'un serveur de développement. Chargé par install.sh après lib/commun.sh.
#
# Le jeton va dans ~/.git-credentials (600), où git le lit pour github.com seulement. En production,
# il n'y en a pas : chaque site privé a sa propre clé, limitée à la lecture de son dépôt.

GITHUB_API="${GITHUB_API:-https://api.github.com}"
GITHUB_NOUVEAU_JETON="https://github.com/settings/personal-access-tokens/new"

# Compte à qui appartient le jeton : réponse de GitHub dans <fichier>, code HTTP sur la sortie.
# Le jeton passe par l'entrée standard : il n'apparaît pas dans la liste des processus.
github_compte() {
  printf 'header = "Authorization: Bearer %s"\n' "$1" \
    | curl -s -K - --max-time 20 -o "$2" -D "$2.entetes" -w '%{http_code}' "$GITHUB_API/user" || true
}

# Nom et adresse inscrits dans les commits, s'ils manquent. L'adresse proposée est celle que GitHub
# fournit pour ne pas rendre publique la vraie.
github_identite() {
  local reponse="$1" nom email
  if ! en_admin git config --global user.name >/dev/null; then
    nom=$(jq -r 'if (.name // "") == "" then .login else .name end' "$reponse")
    demander nom "Nom affiché dans tes commits" '^[^<>]+$'
    en_admin git config --global user.name "$nom"
  fi
  if ! en_admin git config --global user.email >/dev/null; then
    email=$(jq -r '"\(.id)+\(.login)@users.noreply.github.com"' "$reponse")
    demander email "Adresse e-mail de tes commits" '^[^[:space:]<>@]+@[^[:space:]<>@]+$'
    en_admin git config --global user.email "$email"
  fi
}

configurer_github() {
  local jeton code compte expire reponse="$TMP/github.json" aide="Donner l'accès à GitHub pour tes dépôts privés : relancer sudo ./install.sh (voir docs/github.md)"
  if [[ "$PROFIL" == "prod" ]]; then
    info "Profil prod : chaque site privé reçoit sa propre clé GitHub à sa création"; return 0
  fi
  if grep -qsE '^https://[^/]*@github\.com' "$ADMIN_HOME/.git-credentials"; then
    info "Accès GitHub déjà présent : $ADMIN_HOME/.git-credentials"; return 0
  fi
  if (( SIMULATION )); then
    printf '  [simulation] demander le jeton GitHub et créer %s (600)\n' "$ADMIN_HOME/.git-credentials"; return 0
  fi
  if (( INTERACTIF )); then
    info "Jeton GitHub, à créer sur $GITHUB_NOUVEAU_JETON"
    echo "  Choisis tes dépôts, puis la permission Contents en 'Read and write' (guide : docs/github.md)"
  fi
  while true; do
    demander_secret jeton "Jeton GitHub (vide : plus tard)" '^(github_pat_|ghp_)[A-Za-z0-9_]{20,}$'
    if [[ -z "$jeton" ]]; then A_FAIRE+=("$aide"); return 0; fi
    code=$(github_compte "$jeton" "$reponse")
    case "$code" in
      200) break ;;
      401) rouge "GitHub refuse ce jeton : il est incomplet, expiré ou supprimé" ;;
      *)   avertir "GitHub ne répond pas correctement (code $code) : jeton non enregistré"
           A_FAIRE+=("$aide"); return 0 ;;
    esac
  done
  compte=$(jq -r '.login' "$reponse")
  en_admin git config --global --replace-all credential.https://github.com.helper store
  printf 'protocol=https\nhost=github.com\nusername=%s\npassword=%s\n\n' "$compte" "$jeton" \
    | en_admin git credential-store store || die "enregistrement du jeton GitHub impossible"
  info "Accès GitHub enregistré pour le compte $compte : $ADMIN_HOME/.git-credentials"
  expire=$(tr -d '\r' < "$reponse.entetes" | sed -nE 's/^github-authentication-token-expiration: ([0-9]{4}-[0-9]{2}-[0-9]{2}).*/\1/Ip')
  if [[ -n "$expire" ]]; then info "Ce jeton expire le $(date -d "$expire" +%d/%m/%Y)"; fi
  github_identite "$reponse"
}
