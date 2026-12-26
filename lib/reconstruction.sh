# shellcheck shell=bash
# hostkit destination reconstruire : réinstalle des sites avec leurs données, après la perte d'un serveur.
# Chargé par bin/hostkit après lib/destinations.sh.
#
# Tout part de la copie : sa fiche dit comment réinstaller le site, puis viennent le .env, la base et
# les fichiers. Le code est repris sur GitHub. RECONSTRUCTION=<copie> dans la configuration du site
# marque un travail en cours : relancer la commande le reprend du début, sans rien perdre.

# Valeur d'une fiche de site
fiche_lire() { sudo sed -n "s/^$2=//p" "$1" | tail -n 1; }

# Remet le .env de la copie, avec les nouveaux accès à la base. Aucune valeur n'est affichée.
remettre_env() {
  local nom="$1" source="$2" base mdp="" ligne cle sortie="" vues=" "
  base=$(conf_get "$nom" DB)
  if [[ -n "$base" ]]; then
    mdp=$(en_compte "$nom" . sed -n 's/^password="\(.*\)"$/\1/p' .my.cnf)
    [[ -n "$mdp" ]] || die "accès à la base de '$nom' introuvable"
  fi
  while IFS= read -r ligne || [[ -n "$ligne" ]]; do
    if [[ -n "$base" && "$ligne" =~ ^[[:space:]]*(DB_HOST|DB_PORT|DB_SOCKET|DB_DATABASE|DB_USERNAME|DB_PASSWORD|DB_URL|DATABASE_URL)= ]]; then
      cle="${BASH_REMATCH[1]}"
      case "$cle" in
        DB_HOST)     ligne="DB_HOST=localhost" ;;
        DB_PORT)     ligne="DB_PORT=3306" ;;
        DB_DATABASE) ligne="DB_DATABASE=$base" ;;
        DB_USERNAME) ligne="DB_USERNAME=web_$base" ;;
        DB_PASSWORD) ligne="DB_PASSWORD=$mdp" ;;
        # Une adresse complète contiendrait les anciens accès, et passerait avant les autres réglages
        *)           ligne="# $cle retiré par hostkit" ;;
      esac
      [[ "$vues" != *" $cle "* ]] || continue
      vues+="$cle "
    fi
    sortie+="$ligne"$'\n'
  done < <(sudo cat "$source")
  if [[ -n "$base" ]] && en_site "$nom" test -f artisan; then
    [[ "$vues" == *" DB_DATABASE "* ]] || sortie+="DB_DATABASE=$base"$'\n'
    [[ "$vues" == *" DB_USERNAME "* ]] || sortie+="DB_USERNAME=web_$base"$'\n'
    [[ "$vues" == *" DB_PASSWORD "* ]] || sortie+="DB_PASSWORD=$mdp"$'\n'
  fi
  # shellcheck disable=SC2016
  printf '%s' "$sortie" | en_site "$nom" bash -c 'umask 077; cat > .env.hostkit && chmod 600 .env.hostkit && mv .env.hostkit .env' \
    || die "écriture du .env impossible"
  info ".env d'origine remis${base:+, avec les nouveaux accès à la base}"
}

# Pourquoi un site ne peut pas être reconstruit ici ; rien si c'est possible
obstacle_reconstruction() {
  local nom="$1" base="${1//-/_}"
  if [[ -n "$(conf_get "$nom" RECONSTRUCTION)" ]]; then return 0; fi
  if [[ -f "$(conf_file "$nom")" ]]; then echo "déjà installé"
  elif est_protege "$nom" || [[ "$nom" == "$PAGE_NOM" ]] || (( ${#nom} > 28 )); then echo "nom impossible ici"
  elif id "$(compte_site "$nom")" >/dev/null 2>&1 || sudo test -e "$(racine_site "$nom")"; then echo "restes d'une ancienne installation"
  elif [[ -n "$(sudo mariadb -N -e "SHOW DATABASES LIKE '${base//_/\\_}'")" ]]; then echo "une base '$base' existe déjà"
  fi
}

# reconstruire_site <destination> <identifiant> <nom> <copie> <relancer les tâches 0|1>
reconstruire_site() {
  local d="$1" id="$2" nom="$3" date="$4" relancer="$5"
  local fiche archive env copie git php base web racine alias a port taches tunnel attente code
  local alias_gardes=()

  copie_locale "$nom" "$date" || telecharger_copie "$d" "$id" "$nom" "$date"
  fiche="$SAUVEGARDES_BASES/$nom/$date.fiche"; archive="$SAUVEGARDES_BASES/$nom/$date.sql.gz"
  env="$SAUVEGARDES_BASES/$nom/$date.env"; copie="$SAUVEGARDES_FICHIERS/$nom/$date"
  sudo test -f "$fiche" || die "cette copie n'a pas de fiche (faite avant cette version de hostkit).
  Installe le site avec 'hostkit new $nom --git ...', puis : hostkit restaurer $nom $date"

  # Tout est contrôlé avant de créer quoi que ce soit
  [[ "$(fiche_lire "$fiche" PROFIL)" == "prod" ]] || die "cette copie vient d'un serveur de développement"
  git=$(fiche_lire "$fiche" GIT); php=$(fiche_lire "$fiche" PHP); base=$(fiche_lire "$fiche" DB)
  web=$(fiche_lire "$fiche" WEB); racine=$(fiche_lire "$fiche" WEB_ROOT); port=$(fiche_lire "$fiche" WEB_WS_PROXY)
  taches=$(fiche_lire "$fiche" TACHES); tunnel=$(fiche_lire "$fiche" TUNNEL)
  [[ "$git" =~ ^https://[A-Za-z0-9._/-]+$ ]] || die "dépôt inconnu dans la fiche de '$nom'"
  [[ -z "$racine" ]] || valider_root "$racine"
  [[ -z "$port" ]] || valider_port "$port"
  [[ -z "$taches" ]] || valider_taches "$taches" || die "tâches de fond invalides dans la fiche"
  # Le nom public est remis par 'hostkit tunnel', quand le site aura été vérifié
  IFS=, read -r -a alias <<< "$(fiche_lire "$fiche" WEB_ALIASES)"
  for a in "${alias[@]}"; do
    [[ -n "$a" && "$a" != "$tunnel" ]] || continue
    valider_domaine "$a"; alias_gardes+=("$a")
  done
  if [[ -n "$base" ]]; then
    sudo test -f "$archive" || die "la base manque dans cette copie"
    verifier_archive "$archive" || die "base abîmée ou incomplète dans cette copie"
  fi
  [[ "$php" =~ ^[0-9]+\.[0-9]+$ ]] || php="$PHP_VERSION"
  if ! command -v "php-fpm$php" >/dev/null; then
    rouge "PHP $php n'est pas installé ici : '$nom' utilisera PHP $PHP_VERSION"; php="$PHP_VERSION"
  fi

  # 1. Compte et code
  conf_set "$nom" RECONSTRUCTION "$date"
  creer_compte "$nom"
  conf_set "$nom" GIT "$git"
  while true; do
    code=0; (CLE_ATTENDUE=1 cloner_site "$nom" "$git") || code=$?
    if (( code == 0 )); then break; fi
    (( code == 3 )) || die "code de '$nom' non récupéré"
    [[ -t 0 ]] || die "ajoute la clé, puis relance la même commande"
    read -r -p "3. Appuie sur Entrée quand la clé est ajoutée (ou tape 'plus tard') : " a
    [[ -z "$a" ]] || die "'$nom' est en attente de sa clé. Relance la même commande pour continuer."
  done
  # Les données reviennent : les commandes de première installation les abîmeraient
  if [[ -n "$base" ]] || sudo test -d "$copie"; then conf_set "$nom" PREMIERE_FOIS faite; fi

  # 2. PHP, base, .env, données
  installer_pool "$nom" "$php"
  if [[ -n "$base" ]]; then
    creer_base_site "$nom"
    info "Base de la copie du $(date_lisible "$date")"
    restaurer_base "$(conf_get "$nom" DB)" "$archive" || die "restauration de la base impossible"
  fi
  if sudo test -f "$env"; then remettre_env "$nom" "$env"; else creer_env "$nom"; fi
  if sudo test -d "$copie"; then
    info "Fichiers : $(chemins_copie "$copie")"
    restaurer_fichiers "$nom" "$copie" || die "restauration des fichiers impossible"
  fi

  # 3. Site et mise en service
  [[ -z "$port" ]] || conf_set "$nom" WEB_WS_PROXY "$port"
  if [[ "$web" == "on" ]]; then do_web "$nom" "$racine" "$(IFS=,; echo "${alias_gardes[*]:--}")"; fi
  deployer "$nom" 0 1 ""

  # 4. Tâches de fond
  if [[ -n "$taches" ]]; then
    attente=0
    if [[ -n "$base" ]]; then attente=$(sudo mariadb -N -e "SELECT COUNT(*) FROM \`$(conf_get "$nom" DB)\`.jobs" 2>/dev/null) || attente=0; fi
    if (( relancer && attente == 0 )); then
      # shellcheck disable=SC2086  # liste de mots, contrôlée plus haut
      installer_taches "$nom" $taches
    else
      if (( attente > 0 )); then
        rouge "$attente tâche(s) en attente dans la base, peut-être déjà faites par l'ancien serveur : tâches de fond non lancées."
        echo "  Pour vider la file : hostkit artisan $nom queue:clear --force"
      else info "Tâches de fond non lancées, comme demandé"; fi
      echo "  Pour les lancer    : hostkit workers $nom $taches"
    fi
  fi
  conf_set "$nom" RECONSTRUCTION ""
  if [[ -n "$tunnel" ]]; then
    info "Il était publié sur https://$tunnel. Après vérification : hostkit tunnel $nom --domaine $tunnel"
    echo "  (ajoute --public si ce site était ouvert à tous)"
  fi
  vert "'$nom' est reconstruit (copie du $(date_lisible "$date"))"
}

dest_reconstruire() {
  # shellcheck disable=SC2034  # remplies et lues par dest_ouvrir
  local d="${1:-}" nom="" date="" serveur="" moi="" copies="" suite="" tous=0 relancer=0 oui=0
  # shellcheck disable=SC2034
  local RESTIC_DEPOT="" RESTIC_CLE="" CHOIX=0
  local noms=() lignes=() choisis=() n o id code rep reussis=() echecs=()
  [[ "$PROFIL" == "prod" ]] || die "réservé au profil prod. En dev : hostkit new <nom> --git ..., puis hostkit destination recuperer"
  exiger_dest "$d"; shift
  while (( $# )); do
    case "$1" in
      --serveur) serveur="${2:-}"; [[ -n "$serveur" ]] || die "--serveur attend un nom de serveur"; shift 2 ;;
      --copie)   date="${2:-}"; [[ "$date" =~ $FORMAT_DATE ]] || die "copie invalide : '$date'"; shift 2 ;;
      --tous)    tous=1; shift ;;
      --taches)  relancer=1; shift ;;
      --oui)     oui=1; shift ;;
      -*)        die "option inconnue : $1" ;;
      *)         [[ -z "$nom" ]] || die "un seul site attendu, ou --tous"; nom="$1"; shift ;;
    esac
  done
  [[ -z "$nom" ]] || valider_nom "$nom"
  [[ -z "$nom" ]] || (( ! tous )) || die "indique un site, ou --tous"
  [[ -z "$date" || -n "$nom" ]] || die "--copie demande le nom du site"
  dest_ouvrir reconstruire || return 0

  # Les sites, et ce qui empêche certains d'être reconstruits
  mapfile -t noms < <(cut -f2 <<< "$copies" | grep -E '^[a-z0-9][a-z0-9-]{0,39}$' | sort -u)
  if [[ -n "$nom" ]]; then
    awk -F'\t' -v n="$nom" -v d="$date" '$2 == n && (d == "" || $3 == d) {f = 1} END {exit !f}' <<< "$copies" \
      || die "copie de '$nom' introuvable pour '$serveur' dans '$d'"
    o=$(obstacle_reconstruction "$nom")
    [[ -z "$o" ]] || die "'$nom' : $o. Rien n'a été changé. Pour remettre seulement ses données : hostkit destination recuperer $d $nom$suite"
    choisis=("$nom")
  else
    local possibles=()
    for n in "${noms[@]}"; do
      o=$(obstacle_reconstruction "$n")
      if [[ -z "$o" ]]; then possibles+=("$n"); if [[ -n "$(conf_get "$n" RECONSTRUCTION)" ]]; then o="à reprendre"; fi; fi
      lignes+=("$(printf '%-24s copie du %s%s' "$n" "$(date_lisible "$(derniere_copie "$n")")" "${o:+  ($o)}")")
    done
    echo "Sites copiés par '$serveur' :"; printf '  %s\n' "${lignes[@]}"
    if (( ! ${#possibles[@]} )); then info "Aucun site à reconstruire ici"; return 0; fi
    if (( tous )); then choisis=("${possibles[@]}")
    elif [[ ! -t 0 ]]; then
      echo; echo "Ensuite : hostkit destination reconstruire $d <site>|--tous$suite"; return 0
    else
      choisir "Que reconstruire" "Tous les sites possibles (${#possibles[@]})" "${possibles[@]}"
      if (( CHOIX == 0 )); then choisis=("${possibles[@]}"); else choisis=("${possibles[CHOIX - 1]}"); fi
    fi
  fi

  echo; echo "À reconstruire : ${choisis[*]}"
  if (( ! oui )); then
    [[ -t 0 ]] || die "confirmation nécessaire : ajoute --oui (et --taches pour relancer les tâches de fond)"
    echo "Les tâches de fond (envois de mails, tâches planifiées...) ne doivent pas tourner sur deux serveurs à la fois."
    read -r -p "L'ancien serveur est-il définitivement arrêté ? Sinon, elles ne seront pas lancées ici (oui/non) : " rep
    if [[ "$rep" == "oui" ]]; then relancer=1; fi
    read -r -p "Commencer (oui/non) : " rep
    [[ "$rep" == "oui" ]] || die "abandonné, rien n'a été modifié"
  fi

  # Un site en échec n'empêche pas les suivants. 'set -e' ne vaut dans le sous-programme que lancé ainsi.
  for n in "${choisis[@]}"; do
    printf '\n\e[1m== %s\e[0m\n' "$n"
    o="${date:-$(derniere_copie "$n")}"
    id=$(awk -F'\t' -v n="$n" -v d="$o" '$2 == n && $3 == d {print $1; exit}' <<< "$copies")
    set +e; ( set -e; reconstruire_site "$d" "$id" "$n" "$o" "$relancer" ); code=$?; set -e
    if (( code == 0 )); then reussis+=("$n"); else echecs+=("$n"); fi
  done

  printf '\n\e[1m== Bilan\e[0m\n'
  if (( ${#reussis[@]} )); then
    vert "Reconstruits : ${reussis[*]}"
    echo "Ouvre chaque site pour le vérifier avant de le publier."
    for n in "${reussis[@]}"; do
      [[ -n "$(dest_du_site "$n")" ]] || { echo "Sans copie hors du serveur pour l'instant : hostkit destination defaut $d"; break; }
    done
  fi
  if (( ${#echecs[@]} )); then
    rouge "À reprendre : ${echecs[*]}"
    die "corrige, puis relance : hostkit destination reconstruire $d <site>$suite"
  fi
}

# Date de la dernière copie d'un projet, dans la variable 'copies' de l'appelant
derniere_copie() { awk -F'\t' -v n="$1" '$2 == n {print $3; exit}' <<< "$copies"; }
