# shellcheck shell=bash
# hostkit restaurer : remet la base et les fichiers d'un projet depuis une sauvegarde.
# Chargé par bin/hostkit après lib/fichiers.sh.

FORMAT_DATE='^[0-9]{8}-[0-9]{6}$'

dates_bases()    { sudo find "$SAUVEGARDES_BASES/$1" -maxdepth 1 -type f -name '*.sql.gz' -printf '%f\n' 2>/dev/null | sed 's/\.sql\.gz$//' | grep -E "$FORMAT_DATE" | sort -r || true; }
dates_fichiers() { sudo find "$SAUVEGARDES_FICHIERS/$1" -mindepth 1 -maxdepth 1 -type d -printf '%f\n' 2>/dev/null | grep -E "$FORMAT_DATE" | sort -r || true; }
dates_fiches()   { sudo find "$SAUVEGARDES_BASES/$1" -maxdepth 1 -type f -name '*.fiche' -printf '%f\n' 2>/dev/null | sed 's/\.fiche$//' | grep -E "$FORMAT_DATE" | sort -r || true; }
date_lisible()   { printf '%s/%s/%s %s:%s' "${1:6:2}" "${1:4:2}" "${1:0:4}" "${1:9:2}" "${1:11:2}"; }

lister_sauvegardes() {
  local nom="$1" bases fichiers d contenu
  bases=$(dates_bases "$nom"); fichiers=$(dates_fichiers "$nom")
  [[ -n "$bases$fichiers" ]] || { info "Aucune sauvegarde pour '$nom'"; return 0; }
  printf '%-18s %-18s %s\n' DATE SAUVEGARDE CONTENU
  while IFS= read -r d; do
    contenu=""
    if grep -qx "$d" <<< "$bases"; then contenu="base"; fi
    if grep -qx "$d" <<< "$fichiers"; then contenu+="${contenu:+ + }fichiers"; fi
    printf '%-18s %-18s %s\n' "$(date_lisible "$d")" "$d" "$contenu"
  done < <(printf '%s\n%s\n' "$bases" "$fichiers" | sed '/^$/d' | sort -ru)
  echo; echo "Pour restaurer : hostkit restaurer $nom <SAUVEGARDE> [--base|--fichiers]"
}

# Une étape ; en cas d'échec, tout s'arrête et le chemin du retour est affiché
etape_restauration() {
  local titre="$1"; shift
  info "$titre"
  if "$@" >> "$R_JOURNAL" 2>&1 </dev/null; then return 0; fi
  rouge "Échec : $titre"; tail -n 15 "$R_JOURNAL" >&2
  rouge "Le site reste arrêté. L'état d'avant la restauration est dans la sauvegarde $R_SECOURS :"
  rouge "  hostkit restaurer $R_NOM $R_SECOURS"
  rouge "Journal : $R_JOURNAL"
  exit 1
}

programmes_du_projet() {
  local f; f=$(fichier_programmes "$1")
  if [[ -f "$f" ]]; then sed -n 's/^\[program:\(.*\)\]$/\1:*/p' "$f"; fi
}

# Le worker peut mettre des heures à finir sa tâche. Ses données vont être remplacées : on n'attend pas.
arreter_programmes() {
  local p
  for p in "$@"; do
    timeout 30 sudo supervisorctl stop "$p" || sudo supervisorctl signal KILL "$p" || true
  done
  sleep 1
  for p in "$@"; do
    if sudo supervisorctl status "$p" | grep -qE 'RUNNING|STARTING|STOPPING'; then return 1; fi
  done
}

verifier_archive() { sudo sh -c 'gzip -t "$1" && zcat "$1" | tail -n 3 | grep -q "Dump completed"' sh "$1"; }

# Base recréée vide, pour ne pas garder de tables apparues depuis la sauvegarde. Les droits du
# compte de la base sont attachés à son nom : ils sont conservés.
restaurer_base() {
  local base="$1" archive="$2" jeu
  jeu=$(sudo mariadb -N -e "SELECT CONCAT('CHARACTER SET ', default_character_set_name, ' COLLATE ', default_collation_name)
    FROM information_schema.schemata WHERE schema_name = '$base'") || return 1
  sudo mariadb -e "DROP DATABASE IF EXISTS \`$base\`; CREATE DATABASE \`$base\` ${jeu:-CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci}" || return 1
  # shellcheck disable=SC2016
  sudo bash -c 'set -o pipefail; zcat "$1" | mariadb "$2"' bash "$archive" "$base"
}

# Écriture sous le compte du projet : un lien piégé dans le site ne permet pas d'écrire ailleurs.
restaurer_fichiers() {
  local nom="$1" copie="$2" compte dossier f
  dossier=$(dossier_projet "$nom")
  if est_site "$nom"; then compte=$(compte_site "$nom"); else compte="$ADMIN_USER"; fi
  # Le journal d'une base SQLite ne correspond plus à la base restaurée : il l'abîmerait
  while IFS= read -r -d '' f; do
    en_site "$nom" rm -f -- "$f-wal" "$f-shm" "$f-journal" || return 1
  done < <(sudo bash -c 'cd "$1" && find . -type f -size +0 -exec sh -c '\''for f; do
      if [ "$(head -c 15 "$f" | tr -d "\000")" = "SQLite format 3" ]; then printf "%s\0" "$f"; fi; done'\'' sh {} +' bash "$copie")
  sudo rsync -rlptR --rsh="sudo -n -u $compte" "$copie/./" "env:$dossier/"
}

cmd_restaurer() {
  local nom="" date="" base=0 fichiers=0 oui=0 nom_base archive="" copie="" rep laravel=0 attente p
  local programmes=()
  while (( $# )); do
    case "$1" in
      --base)     base=1; shift ;;
      --fichiers) fichiers=1; shift ;;
      --oui)      oui=1; shift ;;
      -*)         die "option inconnue : $1" ;;
      *)          if [[ -z "$nom" ]]; then nom="$1"; elif [[ -z "$date" ]]; then date="$1"; else die "trop d'arguments"; fi; shift ;;
    esac
  done
  valider_nom "$nom"; prerequis
  if [[ -z "$date" ]]; then lister_sauvegardes "$nom"; return 0; fi
  [[ "$date" =~ $FORMAT_DATE ]] || die "sauvegarde invalide : '$date' (liste : hostkit restaurer $nom)"
  [[ -f "$(conf_file "$nom")" ]] && tester "$nom" -d "$(dossier_projet "$nom")" \
    || die "'$nom' n'est pas installé : commence par hostkit new"
  verrou

  if (( ! base && ! fichiers )); then base=1; fichiers=1; rep=tout; else rep=choix; fi
  nom_base=$(conf_get "$nom" DB)
  if (( base )) && sudo test -f "$SAUVEGARDES_BASES/$nom/$date.sql.gz"; then archive="$SAUVEGARDES_BASES/$nom/$date.sql.gz"; fi
  if (( fichiers )) && sudo test -d "$SAUVEGARDES_FICHIERS/$nom/$date"; then copie="$SAUVEGARDES_FICHIERS/$nom/$date"; fi
  [[ -n "$archive$copie" ]] || die "sauvegarde introuvable : $date (liste : hostkit restaurer $nom)"
  if [[ "$rep" == choix ]]; then
    (( ! base )) || [[ -n "$archive" ]] || die "pas de base dans la sauvegarde $date"
    (( ! fichiers )) || [[ -n "$copie" ]] || die "pas de fichiers dans la sauvegarde $date"
  fi
  if [[ -n "$archive" ]]; then
    [[ "$nom_base" =~ ^[a-z0-9_]+$ ]] || die "'$nom' n'a plus de base : hostkit db $nom"
    verifier_archive "$archive" || die "sauvegarde abîmée ou incomplète : $archive. Rien n'a été changé."
  fi

  echo "Restauration de '$nom', sauvegarde du $(date_lisible "$date") :"
  [[ -z "$archive" ]] || echo "  - la base '$nom_base' sera entièrement remplacée"
  [[ -z "$copie" ]]   || echo "  - ces fichiers seront remis, sans supprimer les plus récents : $(chemins_copie "$copie")"
  echo "  - le site sera indisponible pendant l'opération, et ses tâches en cours seront interrompues"
  if (( ! oui )); then
    [[ -t 0 ]] || die "confirmation nécessaire : ajoute --oui"
    read -r -p "Tape le nom du site pour confirmer : " rep
    [[ "$rep" == "$nom" ]] || die "annulé : rien n'a été changé"
  fi

  mkdir -p "$HOME/.local/state/hostkit"
  R_NOM="$nom"; R_JOURNAL="$HOME/.local/state/hostkit/restauration-$nom-$(date +%Y%m%d-%H%M%S).log"
  ( umask 077; : > "$R_JOURNAL" )
  if tester "$nom" -f "$(dossier_projet "$nom")/artisan" && tester "$nom" -f "$(dossier_projet "$nom")/vendor/autoload.php"; then laravel=1; fi
  while IFS= read -r p; do if [[ -n "$p" ]]; then programmes+=("$p"); fi; done < <(programmes_du_projet "$nom")

  # 1. Site fermé, puis sauvegarde de l'état actuel, que rien ne modifie plus
  if (( laravel )); then en_site "$nom" php artisan down --retry=60 >> "$R_JOURNAL" 2>&1 || true; fi
  if (( ${#programmes[@]} )); then
    info "Arrêt des tâches de fond"
    arreter_programmes "${programmes[@]}" >> "$R_JOURNAL" 2>&1 || abandon_restauration "$laravel" "tâches de fond impossibles à arrêter" "${programmes[@]}"
  fi
  info "Sauvegarde de l'état actuel"
  sauvegarder "$nom" >> "$R_JOURNAL" 2>&1 || abandon_restauration "$laravel" "sauvegarde de l'état actuel impossible" "${programmes[@]}"
  R_SECOURS="$S_DATE"
  # Le ménage des vieilles sauvegardes vient de passer
  { [[ -z "$archive" ]] || sudo test -f "$archive"; } && { [[ -z "$copie" ]] || sudo test -d "$copie"; } \
    || abandon_restauration "$laravel" "cette sauvegarde vient d'expirer" "${programmes[@]}"

  # 2. Données
  if [[ -n "$archive" ]]; then etape_restauration "Base '$nom_base'" restaurer_base "$nom_base" "$archive"; fi
  if [[ -n "$copie" ]]; then etape_restauration "Fichiers" restaurer_fichiers "$nom" "$copie"; fi

  # 3. Le code peut être plus récent que la base restaurée
  if (( laravel )); then
    if [[ -n "$archive" ]]; then etape_restauration "Mise à niveau de la base" en_site "$nom" php artisan migrate --force; fi
    etape_restauration "Réouverture du site" en_site "$nom" php artisan up
  fi

  # 4. Des tâches déjà faites ont pu revenir dans la file : les relancer enverrait des mails en double
  attente=0
  if [[ -n "$archive" ]]; then
    attente=$(sudo mariadb -N -e "SELECT COUNT(*) FROM \`$nom_base\`.jobs" 2>/dev/null) || attente=0
  fi
  if (( ${#programmes[@]} )); then
    if (( attente > 0 )); then
      rouge "$attente tâche(s) en attente dans la base restaurée. Elles ont peut-être déjà été faites depuis :"
      rouge "les tâches de fond restent donc arrêtées. Pour vider la file, puis les relancer :"
      echo "  hostkit artisan $nom queue:clear --force"
      echo "  sudo supervisorctl start ${programmes[*]}"
    else
      etape_restauration "Reprise des tâches de fond" sudo supervisorctl start "${programmes[@]}"
    fi
  fi
  if [[ -n "$archive" ]] && ! meme_cle "$nom" "${archive%.sql.gz}.env"; then
    rouge "La clé APP_KEY du .env a changé depuis cette sauvegarde : les données chiffrées seront illisibles."
    rouge "L'ancienne clé est dans ${archive%.sql.gz}.env"
  fi
  if [[ "$(conf_get "$nom" WEB)" == "on" ]]; then verifier_reponse "$nom" / || rouge "Le site ne répond pas normalement"; fi
  vert "'$nom' restauré (sauvegarde du $(date_lisible "$date"))"
  info "Pour revenir en arrière : hostkit restaurer $nom $R_SECOURS"
}

# Avant tout changement de données : rouvre le site et s'arrête
abandon_restauration() {
  local laravel="$1" raison="$2"; shift 2
  if (( $# )); then sudo supervisorctl start "$@" >/dev/null 2>&1 || true; fi
  if (( laravel )); then en_site "$R_NOM" php artisan up >/dev/null 2>&1 || true; fi
  tail -n 10 "$R_JOURNAL" >&2
  die "$raison : aucune donnée n'a été changée"
}

chemins_copie() { sudo find "$1" -mindepth 1 -maxdepth 2 -printf '%P\n' | awk -F/ '{n[$1]++; l[NR]=$0} END {for (i=1;i<=NR;i++) {split(l[i],p,"/"); if (p[2] != "" || n[p[1]] == 1) print l[i]}}' | sort | paste -sd' '; }

# Compare les clés sans jamais les afficher
meme_cle() {
  local actuelle ancienne
  sudo test -f "$2" || return 0
  ancienne=$(sudo sed -n 's/^APP_KEY=//p' "$2"); actuelle=$(en_site "$1" sed -n 's/^APP_KEY=//p' .env 2>/dev/null) || return 0
  [[ -z "$ancienne" || "$ancienne" == "$actuelle" ]]
}
