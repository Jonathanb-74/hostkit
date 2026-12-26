#!/usr/bin/env bash
# Vérifie la syntaxe des scripts et le rendu des modèles. Ne modifie rien.
#   tests/rendu.sh             contrôles génériques
#   tests/rendu.sh --existant  compare aussi avec la configuration en place sur ce serveur
set -euo pipefail

HOSTKIT_DIR="$(dirname "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")")"
# shellcheck source=../lib/commun.sh
source "$HOSTKIT_DIR/lib/commun.sh"

echecs=0
ok() { printf 'ok     %s\n' "$1"; }
ko() { printf 'ÉCHEC  %s\n' "$1"; echecs=$((echecs + 1)); }

# comparer <titre> <attendu> <obtenu>
comparer() {
  if diff -u --label attendu --label obtenu <(printf '%s\n' "$2") <(printf '%s\n' "$3"); then ok "$1"; else ko "$1"; fi
}

# ---------------------------------------------------------------- générique --
for f in "$HOSTKIT_DIR"/bin/* "$HOSTKIT_DIR"/lib/*.sh "$HOSTKIT_DIR"/tests/*.sh "$HOSTKIT_DIR"/install.sh; do
  [[ -f "$f" ]] || continue
  if bash -n "$f"; then ok "syntaxe ${f#"$HOSTKIT_DIR"/}"; else ko "syntaxe ${f#"$HOSTKIT_DIR"/}"; fi
done

HOSTKIT_CONF="$HOSTKIT_DIR/config.example" charger_config
comparer "config.example : valeurs déduites" "/run/php/php8.5-fpm-dev.sock" "$PHP_SOCK"

simple=$(rendre_vhost blog /srv/blog "" "")
comparer "vhost sans alias : ligne retirée" 0 "$(grep -c -e ServerAlias -e ProxyPass -e '^$' <<<"$(sed -n '1,5p' <<<"$simple")" || true)"
complet=$(rendre_vhost blog /srv/blog "a.example.net,b.example.net" 8080)
comparer "vhost avec alias" "    ServerAlias a.example.net b.example.net" "$(grep ServerAlias <<<"$complet")"
comparer "vhost avec WebSocket" 2 "$(grep -c '127.0.0.1:8080/app/' <<<"$complet")"

comparer "caractères spéciaux conservés" 'user = a&b\1/c' \
  "$(rendre php-fpm/pool.conf POOL=x UTILISATEUR='a&b\1/c' SOCKET=/s | grep '^user')"
if rendre php-fpm/pool.conf POOL=x >/dev/null 2>&1; then ko "paramètre manquant refusé"; else ok "paramètre manquant refusé"; fi

for m in laravel-scheduler laravel-worker laravel-reverb demon-php; do
  if rendre "supervisor/$m.conf" NOM=blog DOSSIER=/srv/blog UTILISATEUR=dev PHP_VERSION=8.5 PORT=8080 \
      SCRIPT=bin/x.php JOURNAL=/tmp/x.log NOMBRE=2 ARRET_MAX=3600 >/dev/null; then ok "modèle supervisor $m"; else ko "modèle supervisor $m"; fi
done

# ----------------------------------------------------------------- existant --
if [[ "${1:-}" == "--existant" ]]; then
  HOSTKIT_CONF=/dev/null
  charger_config
  etat="$HOME/.config/claude-rc"
  sans_commentaire() { grep -v '^[#;]' || true; }
  lire() { sed -n "s/^$2=//p" "$etat/$1.env" | tail -1; }

  comparer "service systemd" "$(</etc/systemd/system/claude-rc@.service)" \
    "$(rendre_service_rc "$HOME/bin/claude-rc-loop" | sans_commentaire)"
  comparer "pool PHP-FPM" "$(<"/etc/php/$PHP_VERSION/fpm/pool.d/$ADMIN_USER.conf")" "$(rendre_pool)"
  comparer "service cloudflared" "$(</etc/systemd/system/cloudflared.service)" \
    "$(rendre systemd/cloudflared.service FICHIER_JETON=/etc/cloudflared/token)"

  for site in /etc/apache2/sites-available/projet-*.conf; do
    nom=$(basename "$site" .conf); nom="${nom#projet-}"
    [[ -f "$etat/$nom.env" ]] || continue
    racine=$(lire "$nom" WEB_ROOT)
    docroot="$PROJETS_DIR/$nom"; [[ "$racine" == "." ]] || docroot+="/$racine"
    # Écarts voulus avec 'projet' : blocage des fichiers cachés, vraie adresse dans les journaux
    comparer "vhost $nom" "$(sans_commentaire < "$site")" \
      "$(rendre_vhost "$nom" "$docroot" "$(lire "$nom" WEB_ALIASES)" "$(lire "$nom" WEB_WS_PROXY)" \
         | sans_commentaire | sed -e '/# Fichiers et dossiers cachés/,/^$/d' -e '/# Par le tunnel/,/SetEnvIfExpr/d' \
             -e '/env=par_tunnel$/d' -e 's/ env=!par_tunnel$//')"
  done

  # Workers Laravel : projets qui ont planificateur, file d'attente et Reverb
  for f in /etc/supervisor/conf.d/*.conf; do
    grep -q -- '-reverb\]' "$f" 2>/dev/null || continue
    nom=$(basename "$f" .conf)
    p=(NOM="$nom" DOSSIER="$PROJETS_DIR/$nom" UTILISATEUR="$ADMIN_USER" PHP_VERSION="$PHP_VERSION"
       PORT="$(lire "$nom" WEB_WS_PROXY)" NOMBRE=1 ARRET_MAX=3600)
    rendu=$(for m in scheduler worker reverb; do
      rendre "supervisor/laravel-$m.conf" "${p[@]}" JOURNAL="$PROJETS_DIR/$nom/storage/logs/$m.log"
    done)
    comparer "workers supervisor $nom" "$(grep -v -e '^;' -e '^$' "$f")" "$(grep -v -e '^;' -e '^$' <<<"$rendu")"
  done
fi

echo
if (( echecs )); then rouge "$echecs échec(s)"; exit 1; fi
vert "Tous les contrôles passent"
