#!/usr/bin/env bash
# Vérifie la mise à jour des consignes de Claude : jamais d'écrasement d'un fichier modifié.
# shellcheck disable=SC2034,SC2317,SC2329
set -euo pipefail
HOSTKIT_DIR="$(dirname "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")")"
# shellcheck source=../lib/consignes.sh
source "$HOSTKIT_DIR/lib/consignes.sh"
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
EMPREINTES="$T/empreintes"; ADMIN_USER=x; SIMULATION=0; A="$T/CLAUDE.md"; B="$T/b/CLAUDE.md"; mkdir "$T/b"
echecs=0
egal() { if [[ "$2" == "$3" ]]; then echo "ok     $1"; else echo "ÉCHEC  $1 : attendu '$3', obtenu '$2'"; echecs=1; fi; }
avertir() { :; }
installer_fichier() { CHANGE=0; if ! cmp -s "$1" "$2"; then CHANGE=1; (( SIMULATION )) || cp "$1" "$2"; fi; }
# lancer <modèle> <fichier> : affiche contenu / rappel de comparaison / sessions à relancer
lancer() {
  echo "$1" > "$T/modele"; A_FAIRE=(); CONSIGNES_CHANGEES=0
  installer_fichier_claude "$T/modele" "$2" >/dev/null
  R="$(cat "$2" 2>/dev/null)/${#A_FAIRE[@]}/$CONSIGNES_CHANGEES"
}
lancer v1 "$A"; egal "première installation" "$R" v1/0/0
lancer v1 "$B"; lancer v2 "$A"; egal "non modifié : mis à jour" "$R" v2/0/1
lancer v2 "$A"; egal "rien de nouveau" "$R" v2/0/0
echo perso > "$A"; lancer v3 "$A"; egal "modifié : conservé" "$R" perso/1/0
lancer v4 "$A"; egal "modifié : toujours conservé" "$R" perso/1/0
echo v4 > "$A"; lancer v4 "$A"; lancer v5 "$A"; egal "remis au modèle : suit à nouveau" "$R" v5/0/1
lancer v2 "$B"; egal "chaque fichier a sa propre empreinte" "$R" v2/0/1
echo v2 > "$A"; lancer v6 "$A"; egal "ancienne version remise à la main : conservée" "$R" v2/1/0
rm "$EMPREINTES"; echo v1 > "$B"; lancer v2 "$B"; egal "installation d'avant les empreintes : conservée" "$R" v1/1/0
lancer v1 "$B"; cp "$EMPREINTES" "$T/avant"; SIMULATION=1; lancer v2 "$B"
egal "simulation : rien d'écrit" "$R $(cmp "$EMPREINTES" "$T/avant" && echo même)" "v1/0/1 même"
exit "$echecs"
