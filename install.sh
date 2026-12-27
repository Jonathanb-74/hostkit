#!/usr/bin/env bash
# =============================================================================
#  Installation de hostkit sur un serveur Ubuntu. Relançable sans risque :
#  rien n'est réécrit si c'est déjà en place, et tout fichier système remplacé
#  est d'abord copié dans /var/backups/hostkit.
#
#  Usage : sudo ./install.sh [options]      (./install.sh --help)
# =============================================================================
set -euo pipefail
umask 022
export PATH="$PATH:/usr/local/sbin:/usr/sbin:/sbin"

HOSTKIT_DIR="$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")"
# shellcheck source=lib/commun.sh
source "$HOSTKIT_DIR/lib/commun.sh"
# shellcheck source=lib/github.sh
source "$HOSTKIT_DIR/lib/github.sh"

DEST="/opt/hostkit"
UNIT="/etc/systemd/system/claude-rc@.service"
SAUVEGARDES="/var/backups/hostkit/$(date +%Y%m%d-%H%M%S)"
SIMULATION=0; BASCULE=0; INTERACTIF=1; OPT_PROFIL=""; OPT_USER=""; OPT_FUSEAU=""
A_FAIRE=()   # étapes manuelles rappelées à la fin
CHANGE=0     # 1 si le dernier installer_fichier a modifié quelque chose

usage() {
  cat <<'EOF'
Usage : sudo ./install.sh [options]
  --profil dev|prod   serveur de développement ou de production
  --user <nom>        administrateur : sessions Claude, sudo sans mot de passe
  --fuseau <nom>      fuseau horaire, ex. Europe/Paris (demandé à la première installation)
  --dry-run           affiche ce qui serait fait, sans rien modifier (sans sudo)
  --non-interactif    ne pose aucune question (valeurs par défaut, secrets à compléter)
  --bascule           autorise le remplacement d'une installation 'projet' existante
  -h, --help
EOF
}

while (( $# )); do
  case "$1" in
    --profil)         OPT_PROFIL="${2:-}"; [[ -n "$OPT_PROFIL" ]] || die "--profil attend dev ou prod"; shift 2 ;;
    --user)           OPT_USER="${2:-}"; [[ -n "$OPT_USER" ]] || die "--user attend un nom"; shift 2 ;;
    --fuseau)         OPT_FUSEAU="${2:-}"; [[ -n "$OPT_FUSEAU" ]] || die "--fuseau attend un nom, ex. Europe/Paris"; shift 2 ;;
    --dry-run)        SIMULATION=1; shift ;;
    --non-interactif) INTERACTIF=0; shift ;;
    --bascule)        BASCULE=1; shift ;;
    -h|--help)        usage; exit 0 ;;
    *)                usage >&2; die "option inconnue : $1" ;;
  esac
done
if (( SIMULATION )) || [[ ! -t 0 ]]; then INTERACTIF=0; fi

TMP=$(mktemp -d)
chmod 711 "$TMP"
trap 'rm -rf "$TMP"' EXIT

# ------------------------------------------------------------------- outils --
titre() { printf '\n\e[1m== %s\e[0m\n' "$*"; }
avertir() { printf '\e[33m! %s\e[0m\n' "$*"; }

# Exécute une commande, ou l'affiche seulement en simulation
ex() {
  if (( SIMULATION )); then printf '  [simulation] %s\n' "$*"; else "$@"; fi
}

# Exécute une commande sous l'administrateur
en_admin() {
  runuser -u "$ADMIN_USER" -- env HOME="$ADMIN_HOME" USER="$ADMIN_USER" \
    PATH="$ADMIN_HOME/.local/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin" "$@"
}

# demander <variable> <question> <regex> : la valeur actuelle est proposée par défaut
demander() {
  local -n _var="$1"
  local rep
  (( INTERACTIF )) || return 0
  while true; do
    read -r -p "$2 [${_var}] : " rep
    rep="${rep:-$_var}"
    if [[ "$rep" =~ $3 ]]; then _var="$rep"; return 0; fi
    rouge "Valeur invalide : '$rep'"
  done
}

# demander_secret <variable> <question> <regex> : saisie masquée, vide accepté
demander_secret() {
  local -n _secret="$1"
  _secret=""
  (( INTERACTIF )) || return 0
  while true; do
    read -r -s -p "$2 : " _secret; echo
    if [[ -z "$_secret" || "$_secret" =~ $3 ]]; then return 0; fi
    rouge "Format invalide (caractères inattendus ou trop court)"
  done
}

# installer_fichier <source> <destination> <mode> <propriétaire>
installer_fichier() {
  local src="$1" dest="$2" mode="$3" proprio="$4"
  CHANGE=0
  if [[ -f "$dest" ]] && cmp -s "$src" "$dest"; then info "Déjà à jour : $dest"; return 0; fi
  CHANGE=1
  if (( SIMULATION )); then
    if [[ -e "$dest" ]]; then printf '  [simulation] remplacer %s\n' "$dest"
    else printf '  [simulation] créer %s\n' "$dest"; fi
    return 0
  fi
  if [[ -e "$dest" ]]; then
    install -d -m 700 "$SAUVEGARDES"
    install -d "$SAUVEGARDES$(dirname "$dest")"
    cp -p "$dest" "$SAUVEGARDES$dest"
  fi
  install -m "$mode" -o "$proprio" -g "$(id -gn "$proprio")" "$src" "$dest"
  info "Installé : $dest"
}

# Annule le dernier installer_fichier sur cette destination
restaurer_fichier() {
  if [[ -e "$SAUVEGARDES$1" ]]; then cp -p "$SAUVEGARDES$1" "$1"; else rm -f "$1"; fi
}

# Écrit l'entrée standard dans un fichier 600 de l'administrateur
ecrire_secret() {
  # shellcheck disable=SC2016
  en_admin sh -c 'umask 077; mkdir -p "$(dirname "$1")"; cat > "$1"' sh "$1"
}

# --------------------------------------------------------- 1. vérifications --
verifier() {
  titre "Vérifications"
  # shellcheck disable=SC1091
  [[ "$(. /etc/os-release && echo "$ID")" == "ubuntu" ]] || die "prévu pour Ubuntu uniquement"
  (( SIMULATION )) || [[ $EUID -eq 0 ]] || die "à lancer avec sudo (ou --dry-run pour simuler)"

  if [[ -f "$UNIT" ]] && ! grep -q 'Installé par hostkit' "$UNIT" && (( ! BASCULE )); then
    if (( SIMULATION )); then
      avertir "Installation 'projet' existante : une vraie installation s'arrêterait ici sans --bascule"
    else
      die "une installation 'projet' existe déjà sur ce serveur. Ajoute --bascule pour la remplacer."
    fi
  fi
  info "Ubuntu OK"
}

# La base de données suit l'heure du système : le fuseau se choisit avant de la remplir. Ensuite, le
# changer décale les dates déjà enregistrées ; ce n'est donc fait que sur demande (--fuseau).
fuseau_valide() { [[ "$1" =~ ^[A-Za-z0-9_+-]+(/[A-Za-z0-9_+-]+)*$ && -f "/usr/share/zoneinfo/$1" ]]; }

configurer_fuseau() {
  local actuel voulu="$OPT_FUSEAU"
  titre "Fuseau horaire"
  [[ -z "$voulu" ]] || fuseau_valide "$voulu" || die "fuseau inconnu : '$voulu' (liste : timedatectl list-timezones)"
  actuel=$(timedatectl show -p Timezone --value 2>/dev/null) || actuel=""
  # Etc/UTC est la valeur d'Ubuntu quand personne n'a choisi
  if [[ -z "$voulu" && "$actuel" == "Etc/UTC" && ! -f "$HOSTKIT_CONF" ]]; then
    voulu="Europe/Paris"
    while true; do
      demander voulu "Fuseau horaire" '^[A-Za-z0-9_/+-]+$'
      if fuseau_valide "$voulu"; then break; fi
      rouge "Fuseau inconnu : '$voulu'"; voulu="Europe/Paris"
    done
  fi
  if [[ -z "$voulu" || "$voulu" == "$actuel" ]]; then info "Fuseau : ${actuel:-inconnu}"; return 0; fi
  ex timedatectl set-timezone "$voulu"
  info "Fuseau : $voulu (avant : ${actuel:-inconnu})"
  # MariaDB ne lit le fuseau qu'à son démarrage
  if systemctl is-active --quiet mariadb; then
    ex systemctl restart mariadb
    avertir "Les dates déjà enregistrées dans les bases peuvent s'afficher avec un décalage : vérifie tes sites"
  fi
}

# --------------------------------------------------------- 2. configuration --
configurer() {
  titre "Configuration"
  charger_config
  if [[ -f "$HOSTKIT_CONF" ]]; then
    info "Configuration existante conservée : $HOSTKIT_CONF"
    [[ -z "$OPT_PROFIL" || "$OPT_PROFIL" == "$PROFIL" ]] || die "PROFIL=$PROFIL dans $HOSTKIT_CONF, pas $OPT_PROFIL"
    [[ -z "$OPT_USER" || "$OPT_USER" == "$ADMIN_USER" ]] || die "ADMIN_USER=$ADMIN_USER dans $HOSTKIT_CONF, pas $OPT_USER"
  else
    PROFIL="${OPT_PROFIL:-dev}"
    ADMIN_USER="${OPT_USER:-${SUDO_USER:-$(id -un)}}"
    [[ "$ADMIN_USER" != "root" ]] || ADMIN_USER="dev"
    CF_SUFFIX="-dev"
    # Un tunnel par serveur : deux serveurs sur le même tunnel se partageraient les visites.
    # Avec --bascule, le serveur garde le tunnel de l'ancienne installation.
    (( BASCULE )) || CF_TUNNEL_NAME="hostkit-$(hostname -s)"
    demander PROFIL "Profil (dev ou prod)" '^(dev|prod)$'
  fi
  case "$PROFIL" in
    dev|prod) ;;
    *)    die "profil inconnu : '$PROFIL' (dev ou prod)" ;;
  esac
  if [[ ! -f "$HOSTKIT_CONF" ]]; then
    if [[ "$PROFIL" == "prod" ]]; then
      WEB_DOMAIN="prod.local"; CF_SUFFIX=""; CF_POLICY="prod-acces"; CF_APP_PREFIX="prod - "
      demander RESEAU_LOCAL "Réseau autorisé à ouvrir les sites en direct, ex. 192.168.1.0/24 (vide : aucun)" \
        '^([0-9]{1,3}(\.[0-9]{1,3}){3}/[0-9]{1,2})?$'
    fi
    demander ADMIN_USER    "Administrateur (sessions Claude, sudo)"     '^[a-z_][a-z0-9_-]{0,31}$'
    demander WEB_DOMAIN     "Domaine local des sites"                    '^[a-z0-9.-]+$'
    demander PHP_VERSION    "Version de PHP"                             '^[0-9]+\.[0-9]+$'
    demander CF_ZONE        "Zone Cloudflare (vide : pas de publication)" '^[a-z0-9.-]*$'
    if [[ -n "$CF_ZONE" ]]; then
      demander CF_SUFFIX      "Suffixe des noms publics (ex. -dev)"      '^[a-z0-9-]*$'
      demander CF_POLICY      "Règle Access réutilisable"                '^[A-Za-z0-9 ._-]+$'
      demander CF_TUNNEL_NAME "Nom du tunnel (un par serveur)"           '^[A-Za-z0-9._-]+$'
    fi
    PROJETS_DIR=""; PHP_SOCK=""
    deduire_config
  fi
  [[ "$ADMIN_USER" =~ ^[a-z_][a-z0-9_-]{0,31}$ && "$ADMIN_USER" != "root" ]] || die "administrateur invalide : '$ADMIN_USER'"
  info "Profil $PROFIL, administrateur $ADMIN_USER, projets dans $PROJETS_DIR, PHP $PHP_VERSION"
}

# Modèle config.example, complété avec les valeurs choisies
ecrire_config() {
  local ligne cle
  if [[ -f "$HOSTKIT_CONF" ]]; then return 0; fi
  while IFS= read -r ligne; do
    if [[ "$ligne" =~ ^([A-Z_]+)= ]]; then
      cle="${BASH_REMATCH[1]}"
      printf '%s="%s"\n' "$cle" "${!cle}"
    else
      printf '%s\n' "$ligne"
    fi
  done < "$HOSTKIT_DIR/config.example" > "$TMP/hostkit.conf"
  ex install -d -m 755 "$(dirname "$HOSTKIT_CONF")"
  installer_fichier "$TMP/hostkit.conf" "$HOSTKIT_CONF" 644 root
}

# --------------------------------------------------------------- 3. paquets --
installer_paquets() {
  titre "Paquets"
  local p manquants=() voulus=(
    apache2 mariadb-server mariadb-client supervisor
    "php$PHP_VERSION-fpm" "php$PHP_VERSION-cli" "php$PHP_VERSION-bcmath" "php$PHP_VERSION-curl"
    "php$PHP_VERSION-gd" "php$PHP_VERSION-intl" "php$PHP_VERSION-mbstring" "php$PHP_VERSION-mysql"
    "php$PHP_VERSION-sqlite3" "php$PHP_VERSION-xml" "php$PHP_VERSION-zip"
    composer nodejs npm tmux jq git curl ca-certificates openssl unattended-upgrades cloudflared rsync restic
  )
  if [[ "$PROFIL" == "prod" ]]; then voulus+=(ufw openssh-client); fi
  for p in "${voulus[@]}"; do
    [[ "$(dpkg-query -W -f='${db:Status-Status}' "$p" 2>/dev/null)" == "installed" ]] || manquants+=("$p")
  done
  if (( ${#manquants[@]} == 0 )); then info "Tous les paquets sont installés"; return 0; fi
  info "Paquets à installer : ${manquants[*]}"

  export DEBIAN_FRONTEND=noninteractive
  ex apt-get update -q
  if [[ " ${manquants[*]} " == *" cloudflared "* && ! -f /etc/apt/sources.list.d/cloudflared.list ]]; then
    ex apt-get install -y -q curl ca-certificates
    ex curl -fsSL https://pkg.cloudflare.com/cloudflare-main.gpg -o "$TMP/cloudflare-main.gpg"
    ex install -m 644 "$TMP/cloudflare-main.gpg" /usr/share/keyrings/cloudflare-main.gpg
    echo "deb [signed-by=/usr/share/keyrings/cloudflare-main.gpg] https://pkg.cloudflare.com/cloudflared any main" \
      > "$TMP/cloudflared.list"
    installer_fichier "$TMP/cloudflared.list" /etc/apt/sources.list.d/cloudflared.list 644 root
    ex apt-get update -q
  fi
  if (( ! SIMULATION )) && ! apt-cache show "php$PHP_VERSION-fpm" >/dev/null 2>&1; then
    die "PHP $PHP_VERSION n'est pas disponible dans les dépôts de cette version d'Ubuntu"
  fi
  ex apt-get install -y -q "${manquants[@]}"
}

# -------------------------------------------------------- 4. administrateur --
installer_admin() {
  titre "Administrateur"
  if ! id "$ADMIN_USER" >/dev/null 2>&1; then
    ex adduser --disabled-password --gecos "" "$ADMIN_USER"
    A_FAIRE+=("Donner un accès SSH à $ADMIN_USER (clé dans $ADMIN_HOME/.ssh/authorized_keys)")
    (( SIMULATION )) || deduire_config
  else
    info "Utilisateur existant : $ADMIN_USER"
  fi

  # Nécessaire à hostkit et à la session de management (mises à jour, redémarrage)
  local sudo_ok=0
  if [[ $EUID -eq 0 ]]; then
    if runuser -u "$ADMIN_USER" -- sudo -n true 2>/dev/null; then sudo_ok=1; fi
  elif [[ "$(id -un)" == "$ADMIN_USER" ]] && sudo -n true 2>/dev/null; then sudo_ok=1; fi
  if (( sudo_ok )); then
    info "sudo sans mot de passe déjà actif pour $ADMIN_USER"
  else
    echo "$ADMIN_USER ALL=(ALL) NOPASSWD:ALL" > "$TMP/sudoers"
    if (( ! SIMULATION )); then visudo -cqf "$TMP/sudoers" || die "règle sudo invalide"; fi
    avertir "$ADMIN_USER reçoit sudo sans mot de passe"
    installer_fichier "$TMP/sudoers" /etc/sudoers.d/hostkit-admin 440 root
  fi

  local d
  for d in "$PROJETS_DIR" "$PROJETS_DIR/mgmt" "$ADMIN_HOME/.config" "$ADMIN_HOME/.config/claude-rc" "$ADMIN_HOME/.claude"; do
    [[ -d "$d" ]] || ex install -d -m 755 -o "$ADMIN_USER" -g "$ADMIN_USER" "$d"
  done
  if [[ "$PROFIL" == "prod" ]]; then
    # Chaque site a son dossier et son compte ; rien n'est servi depuis celui de l'administrateur
    [[ -d "$WWW_DIR" ]] || ex install -d -m 755 "$WWW_DIR"
    return 0
  fi
  # Apache doit pouvoir traverser le dossier personnel (sans pouvoir le lister)
  if [[ -d "$ADMIN_HOME" ]] && (( ! (8#$(stat -c %a "$ADMIN_HOME") & 1) )); then ex chmod o+x "$ADMIN_HOME"; fi
}

# --------------------------------------------------------------- 5. hostkit --
installer_hostkit() {
  titre "hostkit"
  if [[ "$HOSTKIT_DIR" == "$DEST" ]]; then
    info "Lancé depuis $DEST : pas de copie"
  elif (( SIMULATION )); then
    printf '  [simulation] copier hostkit dans %s (propriétaire root)\n' "$DEST"
  else
    local f
    rm -rf "$DEST.nouveau"
    mkdir "$DEST.nouveau"
    for f in bin lib templates page claude docs config.example install.sh README.md LICENSE; do
      cp -r "$HOSTKIT_DIR/$f" "$DEST.nouveau/"
    done
    chown -R root:root "$DEST.nouveau"
    chmod -R u+rwX,go+rX,go-w "$DEST.nouveau"
    rm -rf "$DEST.ancien"
    [[ ! -d "$DEST" ]] || mv "$DEST" "$DEST.ancien"
    mv "$DEST.nouveau" "$DEST"
    rm -rf "$DEST.ancien"
    info "Copié dans $DEST"
  fi
  ex ln -sfn "$DEST/bin/hostkit" /usr/local/bin/hostkit
  ex ln -sfn "$DEST/bin/projet" /usr/local/bin/projet
  ecrire_config
  if [[ -e "$ADMIN_HOME/bin/projet" ]]; then
    A_FAIRE+=("Mettre de côté l'ancien $ADMIN_HOME/bin/projet, qui peut passer avant l'alias dans le PATH")
  fi
}

# --------------------------------------------------------------- 6. secrets --
configurer_mariadb() {
  local cnf="$ADMIN_HOME/.my.cnf" mdp existe
  if [[ "$PROFIL" == "prod" ]]; then
    info "Profil prod : chaque site reçoit ses propres identifiants MariaDB à sa création"; return 0
  fi
  if [[ -f "$cnf" ]]; then info "Identifiants MariaDB déjà présents : $cnf"; return 0; fi
  if (( SIMULATION )); then
    printf "  [simulation] créer l'utilisateur MariaDB %s et %s (600)\n" "$ADMIN_USER" "$cnf"; return 0
  fi
  systemctl enable --now mariadb >/dev/null 2>&1 || die "MariaDB ne démarre pas (journalctl -u mariadb)"
  existe=$(mariadb -N -e "SELECT COUNT(*) FROM mysql.user WHERE User='$ADMIN_USER' AND Host='localhost'") \
    || die "connexion à MariaDB en root impossible"
  if (( existe )); then
    demander_secret mdp "Mot de passe actuel de l'utilisateur MariaDB $ADMIN_USER (vide : plus tard)" '^[A-Za-z0-9_.@%+=:,-]+$'
    if [[ -z "$mdp" ]]; then
      A_FAIRE+=("Créer $cnf : l'utilisateur MariaDB $ADMIN_USER existe déjà (format dans docs/reglages.md)"); return 0
    fi
  else
    demander_secret mdp "Mot de passe MariaDB pour $ADMIN_USER (vide : généré)" '^[A-Za-z0-9_.@%+=:,-]{12,}$'
    [[ -n "$mdp" ]] || mdp=$(openssl rand -hex 24)
    mariadb <<<"CREATE USER '$ADMIN_USER'@'localhost' IDENTIFIED BY '$mdp';
GRANT ALL PRIVILEGES ON *.* TO '$ADMIN_USER'@'localhost';" || die "création de l'utilisateur MariaDB impossible"
  fi
  printf '[client]\nuser=%s\npassword="%s"\n' "$ADMIN_USER" "$mdp" | ecrire_secret "$cnf"
  if en_admin mariadb -e 'SELECT 1' >/dev/null 2>&1; then info "Identifiants MariaDB enregistrés : $cnf"
  else avertir "Connexion MariaDB refusée avec $cnf"; A_FAIRE+=("Corriger le mot de passe dans $cnf"); fi
}

configurer_cloudflare() {
  local env="$ADMIN_HOME/.config/cloudflare/env" jeton
  if [[ -f "$env" ]]; then info "Jeton Cloudflare déjà présent : $env"; return 0; fi
  if [[ -z "$CF_ZONE" ]]; then info "Pas de zone Cloudflare : publication désactivée"; return 0; fi
  if (( SIMULATION )); then printf '  [simulation] demander le jeton Cloudflare et créer %s (600)\n' "$env"; return 0; fi
  demander_secret jeton "Jeton API Cloudflare (vide : plus tard)" '^[A-Za-z0-9_-]{20,}$'
  if [[ -z "$jeton" ]]; then A_FAIRE+=("Créer $env avec le jeton Cloudflare (voir docs/cloudflare.md)"); return 0; fi
  printf 'CF_API_TOKEN=%s\n' "$jeton" | ecrire_secret "$env"
  info "Jeton Cloudflare enregistré : $env"
  A_FAIRE+=("Vérifier que la règle Access '$CF_POLICY' existe dans Zero Trust (Access > Policies)")
}

# -------------------------------------------------------------- 7. services --
configurer_services() {
  titre "Services"
  local m manquants=() sortie pool="/etc/php/$PHP_VERSION/fpm/pool.d/$ADMIN_USER.conf"
  for m in proxy_fcgi setenvif rewrite headers proxy_http proxy_wstunnel; do
    [[ -e "/etc/apache2/mods-enabled/$m.load" ]] || manquants+=("$m")
  done
  if (( ${#manquants[@]} )); then
    ex a2enmod -q "${manquants[@]}"
    if (( ! SIMULATION )); then
      sortie=$(apache2ctl configtest 2>&1) || { rouge "$sortie"; die "configuration Apache invalide"; }
    fi
    ex systemctl restart apache2
  else
    info "Modules Apache déjà actifs"
  fi

  CHANGE=0
  if [[ "$PROFIL" == "dev" ]]; then
    rendre_pool > "$TMP/pool.conf"
    installer_fichier "$TMP/pool.conf" "$pool" 644 root
  fi
  if (( CHANGE )); then
    if (( ! SIMULATION )) && ! sortie=$("php-fpm$PHP_VERSION" -t 2>&1); then
      restaurer_fichier "$pool"
      rouge "$sortie"; die "configuration PHP-FPM invalide, état précédent restauré"
    fi
    ex systemctl reload-or-restart "php$PHP_VERSION-fpm"
  fi

  for m in apache2 "php$PHP_VERSION-fpm" mariadb supervisor; do
    if systemctl is-enabled --quiet "$m" 2>/dev/null && systemctl is-active --quiet "$m"; then
      info "Service actif : $m"
    else
      ex systemctl enable --now "$m"
    fi
  done
  if [[ "$PROFIL" == "prod" ]]; then configurer_prod; fi
}

# Pare-feu et sauvegarde quotidienne, en prod seulement
configurer_prod() {
  local port ports modif=0
  # Port SSH autorisé AVANT l'activation, pour ne pas couper l'accès au serveur
  ports=$(sshd -T 2>/dev/null | awk '$1 == "port" {print $2}') || true
  for port in ${ports:-22}; do ex ufw allow "$port/tcp" comment SSH; done
  if [[ -n "$RESEAU_LOCAL" ]]; then ex ufw allow from "$RESEAU_LOCAL" to any port 80 proto tcp comment "Sites en direct"; fi
  ex ufw --force enable

  rendre systemd/hostkit-sauvegarde.service UTILISATEUR="$ADMIN_USER" > "$TMP/sauvegarde.service"
  installer_fichier "$TMP/sauvegarde.service" /etc/systemd/system/hostkit-sauvegarde.service 644 root
  modif=$CHANGE
  installer_fichier "$MODELES_DIR/systemd/hostkit-sauvegarde.timer" /etc/systemd/system/hostkit-sauvegarde.timer 644 root
  if (( modif || CHANGE )); then ex systemctl daemon-reload; fi
  ex systemctl enable --now hostkit-sauvegarde.timer
  A_FAIRE+=("Choisir où copier les sauvegardes hors de ce serveur : hostkit destination (docs/sauvegardes.md)")
}

# ---------------------------------------------------------------- 8. Claude --
# Un fichier déjà présent et différent n'est jamais écrasé : la différence est affichée
installer_fichier_claude() {
  local src="$1" dest="$2"
  if [[ -f "$dest" ]] && ! cmp -s "$src" "$dest"; then
    avertir "$dest existe et diffère du modèle : conservé"
    diff -u --label "actuel" --label "modèle hostkit" "$dest" "$src" || true
    A_FAIRE+=("Comparer $dest avec le modèle de hostkit (différences affichées plus haut)")
    return 0
  fi
  installer_fichier "$src" "$dest" 644 "$ADMIN_USER"
}

installer_claude() {
  titre "Claude Code"
  if [[ -x "$ADMIN_HOME/.local/bin/claude" ]]; then
    info "Claude Code déjà installé"
  elif (( SIMULATION )); then
    printf '  [simulation] installer Claude Code pour %s (https://claude.ai/install.sh)\n' "$ADMIN_USER"
  else
    curl -fsSL https://claude.ai/install.sh -o "$TMP/claude-install.sh" || die "téléchargement de Claude Code impossible"
    chmod 644 "$TMP/claude-install.sh"
    en_admin bash "$TMP/claude-install.sh" || die "installation de Claude Code impossible"
  fi

  rendre ../claude/CLAUDE.global.md PHP_VERSION="$PHP_VERSION" > "$TMP/global.md"
  local mgmt="CLAUDE.mgmt.md"
  if [[ "$PROFIL" == "prod" ]]; then mgmt="CLAUDE.mgmt.prod.md"; fi
  rendre "../claude/$mgmt" ADMIN_USER="$ADMIN_USER" PROJETS_DIR="$PROJETS_DIR" WWW_DIR="$WWW_DIR" \
    CF_SUFFIX="$CF_SUFFIX" CF_ZONE="${CF_ZONE:-<zone non configurée>}" > "$TMP/mgmt.md"
  installer_fichier_claude "$TMP/global.md" "$ADMIN_HOME/.claude/CLAUDE.md"
  installer_fichier_claude "$HOSTKIT_DIR/claude/settings.json" "$ADMIN_HOME/.claude/settings.json"
  installer_fichier_claude "$TMP/mgmt.md" "$PROJETS_DIR/mgmt/CLAUDE.md"

  local args=(setup)
  (( ! BASCULE )) || args+=(--bascule)
  if (( SIMULATION )); then
    printf '  [simulation] %s : hostkit %s (service %s)\n' "$ADMIN_USER" "${args[*]}" "$UNIT"
  else
    en_admin "$DEST/bin/hostkit" "${args[@]}" || die "'hostkit setup' a échoué"
  fi

  [[ -f "$ADMIN_HOME/.claude/.credentials.json" ]] || A_FAIRE+=("Se déconnecter du serveur puis se reconnecter en tant que $ADMIN_USER : sans cela, la commande claude est introuvable" "Connecter Claude : claude auth login")
  [[ -f "$ADMIN_HOME/.config/claude-rc/mgmt.env" ]] || A_FAIRE+=("Démarrer la session de management : hostkit new mgmt")
  A_FAIRE+=("Créer la routine quotidienne si elle n'existe pas : $DEST/claude/routine-maj.md")
}

# ----------------------------------------------------------------- 9. bilan --
bilan() {
  titre "Bilan"
  local s
  if (( ! SIMULATION )); then
    for s in apache2 "php$PHP_VERSION-fpm" mariadb supervisor; do
      if systemctl is-active --quiet "$s"; then vert "$s : actif"; else rouge "$s : inactif (journalctl -u $s)"; fi
    done
    if [[ "$PROFIL" == "prod" ]]; then ufw status | head -n 1
    elif [[ -S "$PHP_SOCK" ]]; then vert "Socket PHP : $PHP_SOCK"; else rouge "Socket PHP absent : $PHP_SOCK"; fi
    [[ ! -d "$SAUVEGARDES" ]] || info "Fichiers remplacés sauvegardés dans $SAUVEGARDES"
  fi
  if (( ${#A_FAIRE[@]} )); then
    echo; echo "Reste à faire à la main :"
    printf '  - %s\n' "${A_FAIRE[@]}"
  fi
  echo
  if (( SIMULATION )); then vert "Simulation terminée : rien n'a été modifié"; else vert "Installation terminée"; fi
}

verifier
configurer_fuseau
configurer
installer_paquets
installer_admin
installer_hostkit
titre "Secrets"
configurer_mariadb
configurer_github
configurer_cloudflare
configurer_services
installer_claude
bilan
