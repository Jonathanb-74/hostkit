#!/usr/bin/env bash
# Vérifie la réponse automatique à la question de confiance de Claude Code, avec une
# fausse question affichée dans un serveur tmux dédié (aucune session réelle touchée).
set -euo pipefail

HOSTKIT_DIR="$(dirname "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")")"
# shellcheck source=../lib/commun.sh
source "$HOSTKIT_DIR/lib/commun.sh"

# Faux Claude : affiche la question, puis écrit la réponse retenue dans un fichier
if [[ "${1:-}" == "--faux" ]]; then
  mode="$2"; sortie="$3"
  if [[ "$mode" == "texte" ]]; then
    read -r -p "Trust this folder? [y/N] " rep
    echo "$rep" > "$sortie"; sleep 30; exit 0
  fi
  choix=("No, exit" "Yes, I trust this folder"); pos=0
  [[ "$mode" == "menu-oui" ]] && pos=1
  while true; do
    clear
    echo "Quick safety check: is this a project you created or one you trust?"
    for i in 0 1; do
      if (( i == pos )); then echo " ❯ ${choix[i]}"; else echo "   ${choix[i]}"; fi
    done
    IFS= read -rsn1 touche
    if [[ "$touche" == $'\e' ]]; then
      read -rsn2 suite
      if [[ "$suite" == "[B" || "$suite" == "OB" ]]; then pos=$(( (pos + 1) % 2 )); fi
    elif [[ -z "$touche" ]]; then
      echo "${choix[pos]}" > "$sortie"; sleep 30; exit 0
    fi
  done
fi

s="hostkit-test-$$"
tmp=$(mktemp -d)
trap 'tmux -L "$s" kill-server 2>/dev/null || true; rm -rf "$tmp"' EXIT

echecs=0
essai() {
  local mode="$1" attendu="$2" obtenu="" i
  tmux -L "$s" new-session -d -s "$s" -x 200 -y 50 "$(readlink -f "$0")" --faux "$mode" "$tmp/$mode"
  for i in {1..20}; do
    sleep 0.25
    if repondre_confiance "$s" "$(tmux -L "$s" capture-pane -p -J -t "$s")" >/dev/null; then break; fi
  done
  for i in {1..20}; do [[ -s "$tmp/$mode" ]] && break; sleep 0.1; done
  if [[ -s "$tmp/$mode" ]]; then obtenu=$(<"$tmp/$mode"); fi
  tmux -L "$s" kill-server
  if [[ "$obtenu" == "$attendu" ]]; then printf 'ok     %s\n' "$mode"
  else printf 'ÉCHEC  %s : attendu « %s », obtenu « %s »\n' "$mode" "$attendu" "$obtenu"; echecs=1; fi
}

essai menu "Yes, I trust this folder"
essai menu-oui "Yes, I trust this folder"
essai texte "y"
if repondre_confiance "$s" "Trust this folder? Yes" >/dev/null 2>&1; then
  echo "ÉCHEC  répond alors que la question est déjà passée"; echecs=1
else
  echo "ok     question déjà passée : pas de réponse"
fi
exit "$echecs"
