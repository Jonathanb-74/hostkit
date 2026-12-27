# shellcheck shell=bash
# Consignes et réglages de Claude installés par hostkit. Chargé par install.sh.
#
# L'empreinte de chaque fichier installé est gardée : s'il n'a pas changé depuis, personne ne l'a
# modifié et il peut suivre le nouveau modèle. Sinon il est conservé, et la différence est affichée.

EMPREINTES="/etc/hostkit/consignes.sha256"

empreinte() { sha256sum < "$1" | cut -d' ' -f1; }

retenir_empreinte() {
  local dest="$1" h
  (( ! SIMULATION )) || return 0
  h=$(empreinte "$dest")
  if grep -qsxF "$h  $dest" "$EMPREINTES"; then return 0; fi
  { grep -vsE "^[0-9a-f]{64}  ${dest//./\\.}\$" "$EMPREINTES" || true; printf '%s  %s\n' "$h" "$dest"; } > "$EMPREINTES.tmp"
  chmod 644 "$EMPREINTES.tmp"
  mv "$EMPREINTES.tmp" "$EMPREINTES"
}

installer_fichier_claude() {
  local src="$1" dest="$2"
  if [[ -f "$dest" ]] && ! cmp -s "$src" "$dest" \
      && ! grep -qsxF "$(empreinte "$dest")  $dest" "$EMPREINTES"; then
    avertir "$dest existe et diffère du modèle : conservé"
    diff -u --label "actuel" --label "modèle hostkit" "$dest" "$src" || true
    A_FAIRE+=("Comparer $dest avec le modèle de hostkit (différences affichées plus haut)")
    return 0
  fi
  installer_fichier "$src" "$dest" 644 "$ADMIN_USER"
  # Seulement après une première installation : les sessions ouvertes gardent les anciennes consignes
  if (( CHANGE )) && [[ -f "$EMPREINTES" ]] && grep -qF "  $dest" "$EMPREINTES"; then CONSIGNES_CHANGEES=1; fi
  retenir_empreinte "$dest"
}
