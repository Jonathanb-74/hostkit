#!/usr/bin/env bash
# Vérifie l'enregistrement de l'accès à GitHub, dans un faux dossier personnel et avec un faux GitHub.
set -euo pipefail
HOSTKIT_DIR="$(dirname "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")")"
# shellcheck source=../lib/commun.sh
source "$HOSTKIT_DIR/lib/commun.sh"
# shellcheck source=../lib/github.sh
source "$HOSTKIT_DIR/lib/github.sh"

T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
TMP="$T/tmp"; ADMIN_HOME="$T/home"; mkdir "$TMP"
BON="github_pat_$(printf 'A%.0s' {1..40})"; PERIME="github_pat_$(printf 'B%.0s' {1..40})"
echecs=0
egal() { if [[ "$2" == "$3" ]]; then echo "ok     $1"; else echo "ÉCHEC  $1 : attendu '$3', obtenu '$2'"; echecs=1; fi; }

en_admin() { env -u XDG_CONFIG_HOME HOME="$ADMIN_HOME" GIT_CONFIG_NOSYSTEM=1 "$@"; }
avertir() { echo "$*"; }
demander() { :; }   # accepte la valeur proposée
demander_secret() { local -n _s="$1"; _s="${SAISIES[0]:-}"; SAISIES=("${SAISIES[@]:1}"); }
curl() {
  local sortie="" entetes="" conf; conf=$(cat)
  printf '%s\n' "$*" >> "$T/arguments"
  while (( $# )); do case "$1" in -o) sortie="$2" ;; -D) entetes="$2" ;; esac; shift; done
  : > "$entetes"
  if [[ -n "${PANNE:-}" ]]; then printf 000; return 7; fi
  if [[ "$conf" != *"Bearer $BON\""* ]]; then printf 401; return 0; fi
  printf 'HTTP/2 200\r\ngithub-authentication-token-expiration: 2027-12-26 10:00:00 UTC\r\n' > "$entetes"
  echo '{"login":"moi","id":42,"name":null}' > "$sortie"; printf 200
}
git_moi() { en_admin git config --global "$1" || true; }
# lancer <saisie>... : installation neuve, avec ces réponses à la question du jeton
lancer() { rm -rf "$ADMIN_HOME"; mkdir "$ADMIN_HOME"; relancer "$@"; }
relancer() { SAISIES=("$@"); A_FAIRE=(); configurer_github > "$T/sortie" 2>&1; }
F="$ADMIN_HOME/.git-credentials"
PROFIL=dev; SIMULATION=0; INTERACTIF=1

lancer "$PERIME" "$BON"
egal "jeton refusé puis accepté" "$(cat "$F")" "https://moi:$BON@github.com"
egal "lisible par l'administrateur seulement" "$(stat -c %a "$F")" 600
egal "date d'expiration" "$(grep -c '26/12/2027' "$T/sortie")" 1
egal "nom des commits" "$(git_moi user.name)" moi
egal "adresse des commits" "$(git_moi user.email)" 42+moi@users.noreply.github.com
egal "git retrouve le jeton" "$(printf 'protocol=https\nhost=github.com\n\n' | GIT_TERMINAL_PROMPT=0 en_admin git credential fill | sed -n 's/^password=//p')" "$BON"
egal "rien pour un autre site" "$(printf 'protocol=https\nhost=example.net\n\n' | GIT_TERMINAL_PROMPT=0 en_admin git credential fill 2>/dev/null | grep -c '^password' || true)" 0
egal "jeton jamais affiché" "$(grep -c github_pat_ "$T/sortie" "$T/arguments" | cut -d: -f2 | paste -sd+ | bc)" 0
relancer
egal "deuxième passage : rien à demander" "$(grep -c 'déjà présent' "$T/sortie")/${#A_FAIRE[@]}" 1/0

rm "$F"; en_admin git config --global user.name "Prénom Nom"; en_admin git config --global user.email a@example.net
relancer "$BON"
egal "identité déjà réglée : conservée" "$(git_moi user.name) $(git_moi user.email)" "Prénom Nom a@example.net"
printf 'https://x:y@example.net\n' > "$F"
relancer "$BON"
egal "autres accès conservés" "$(wc -l < "$F")" 2

lancer ""
egal "plus tard : rappelé, rien d'écrit" "${#A_FAIRE[@]}/$(find "$ADMIN_HOME" -type f | wc -l)" 1/0
PANNE=1; lancer "$BON"; PANNE=""
egal "GitHub injoignable : rappelé, rien d'écrit" "${#A_FAIRE[@]}/$(find "$ADMIN_HOME" -type f | wc -l)" 1/0
SIMULATION=1; lancer "$BON"; SIMULATION=0
egal "simulation : rien d'écrit" "$(find "$ADMIN_HOME" -type f | wc -l)" 0
PROFIL=prod; lancer "$BON"
egal "production : pas de jeton" "${#A_FAIRE[@]}/$(find "$ADMIN_HOME" -type f | wc -l)" 0/0
exit "$echecs"
