#!/usr/bin/env bash
# Vérifie 'hostkit restart --tous' avec de fausses sessions : aucun service n'est touché.
# shellcheck disable=SC2034,SC2317,SC2329
set -euo pipefail
HOSTKIT_DIR="$(dirname "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")")"
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
echecs=0
egal() { if [[ "$2" == "$3" ]]; then echo "ok     $1"; else echo "ÉCHEC  $1 : attendu '$3', obtenu '$2'"; echecs=1; fi; }
# Seulement les fonctions utiles de bin/hostkit
# shellcheck disable=SC1090
source <(sed -n '/^sessions_a_relancer() {/,/^cmd_restart() {/p' "$HOSTKIT_DIR/bin/hostkit" | sed '$d')

PROJETS_DIR="$T/projets"; mkdir -p "$PROJETS_DIR"/{blog,arrete,mgmt,zoo,casse}
die() { echo "Erreur : $*"; exit 1; }; info() { :; }; vert() { echo "$*"; }; prerequis() { :; }; verrou() { :; }
est_protege() { [[ "$1" == mgmt ]]; }
service() { echo "$1"; }
etat() { case "$1" in arrete) echo inactive ;; casse) echo failed ;; *) echo active ;; esac; }
sudo() { echo "$3" >> "$T/relances"; }
attendre_demarrage() { [[ "$1" != "${KO:-}" ]]; }
dans_une_session() { [[ -n "${SESSION:-}" ]]; }
lancer() { : > "$T/relances"; code=0; ( restart_tous ) > "$T/sortie" || code=$?; R="$(paste -sd' ' "$T/relances")"; }

lancer; egal "mgmt en dernier, session arrêtée ignorée" "$R/$code" "blog casse zoo mgmt/0"
KO=blog lancer; egal "un échec n'arrête pas les autres" "$R/$code" "blog casse zoo mgmt/1"
egal "échec nommé" "$(grep -c ': blog$' "$T/sortie")" 1
SESSION=1 lancer; egal "refusé depuis une session Claude" "$R/$code" "/1"
rm -r "${PROJETS_DIR:?}"/*; lancer; egal "aucune session" "$R/$code" "/0"
exit "$echecs"
