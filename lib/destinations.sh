# shellcheck shell=bash
# Copies des sauvegardes hors du serveur, avec restic : chiffrées avant l'envoi, et seul ce qui a
# changé est transmis. Chargé par bin/hostkit après lib/restauration.sh.
#
#   /etc/hostkit/destinations/           réservé à root
#     cle                                clé de chiffrement des copies de CE serveur
#     <destination>.conf                 adresse et, pour S3, identifiants
#     <destination>_ed25519[.pub]        clé SSH propre à une destination SFTP
#   ~/.config/claude-rc/<site>.env       DESTINATIONS=nas,s3  ('aucune' ; absent : choix par défaut)
#   ~/.config/claude-rc/_destinations.env  DEFAUT=nas
#
# Chaque serveur a son propre dépôt restic dans la destination ; ses sites s'y partagent la place.

DEST_DIR="/etc/hostkit/destinations"
DEST_CLE="$DEST_DIR/cle"
DEST_CONF="_destinations"
DEST_ETAT="$HOME/.local/state/hostkit/envois"
# Copies gardées dans chaque destination, par site
DEST_GARDER=(--keep-daily 14 --keep-weekly 8 --keep-monthly 6)

valider_dest() {
  [[ "${1:-}" =~ ^[a-z0-9][a-z0-9-]{0,29}$ && "$1" != "aucune" && "$1" != "defaut" && "$1" != "cle" ]] \
    || die "nom de destination invalide : '${1:-}' (minuscules, chiffres et tirets)"
}
dest_existe() { sudo test -f "$DEST_DIR/$1.conf"; }
exiger_dest() { valider_dest "${1:-}"; dest_existe "$1" || die "destination '$1' inconnue (hostkit destination)"; }
dest_lire()   { sudo sed -n "s/^$2=//p" "$DEST_DIR/$1.conf" | tail -n 1; }
dest_liste()  { sudo find "$DEST_DIR" -maxdepth 1 -name '*.conf' -printf '%f\n' 2>/dev/null | sed 's/\.conf$//' | sort || true; }

# Destinations d'un site, une par ligne
dest_du_site() {
  local v; v=$(conf_get "$1" DESTINATIONS)
  [[ -n "$v" ]] || v=$(conf_get "$DEST_CONF" DEFAUT)
  if [[ -n "$v" && "$v" != "aucune" ]]; then tr ',' '\n' <<< "$v"; fi
}

# en_restic <destination> <arguments restic>... : lancé en root, dans le dossier RESTIC_DANS s'il est donné.
# Les secrets restent dans les fichiers de root : jamais en argument ni à l'écran.
# shellcheck disable=SC2016
en_restic() {
  local d="$1"; shift
  sudo bash -c '
    set -euo pipefail
    dir=$1 d=$2 dans=$3 depot=$4 cle=$5 delai=$6; shift 6
    lire() { sed -n "s/^$1=//p" "$dir/$d.conf" | tail -n 1; }
    export RESTIC_PASSWORD_FILE="$cle" RESTIC_CACHE_DIR=/var/cache/hostkit-restic RESTIC_REPOSITORY="${depot:-$(lire DEPOT)}"
    options=()
    if [ "$(lire TYPE)" = sftp ]; then
      options=(-o "sftp.args=-p $(lire PORT) -i $dir/${d}_ed25519 -o IdentitiesOnly=yes -o BatchMode=yes -o LogLevel=ERROR -o ConnectTimeout=20 -o ServerAliveInterval=30 -o StrictHostKeyChecking=accept-new -o UserKnownHostsFile=$dir/known_hosts")
    else
      AWS_ACCESS_KEY_ID=$(lire CLE_ACCES); AWS_SECRET_ACCESS_KEY=$(lire CLE_SECRETE); AWS_DEFAULT_REGION=$(lire REGION)
      export AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY AWS_DEFAULT_REGION
    fi
    [ -z "$dans" ] || cd "$dans"
    exec ${delai:+timeout "$delai"} restic "${options[@]}" --retry-lock 5m "$@"' \
    bash "$DEST_DIR" "$d" "${RESTIC_DANS:-}" "${RESTIC_DEPOT:-}" "${RESTIC_CLE:-$DEST_CLE}" "${RESTIC_DELAI:-}" "$@"
}

# Contrôle rapide : restic insiste un quart d'heure quand un serveur S3 ne répond pas.
# Codes : 0 prête, 10 pas encore de dépôt, 12 autre clé, 124 pas de réponse. Détail dans DEST_ERREUR.
controler_dest() {
  local code=0
  DEST_ERREUR=$(RESTIC_DELAI=60 en_restic "$1" cat config </dev/null 2>&1) || code=$?
  case "$code" in
    0)   DEST_ERREUR="" ;;
    10)  DEST_ERREUR="jamais préparée : hostkit destination tester $1" ;;
    12)  DEST_ERREUR="un dépôt existe déjà à cet endroit, avec une autre clé de chiffrement : $(dest_lire "$1" DEPOT)" ;;
    124) DEST_ERREUR="pas de réponse, ou identifiants refusés : $(dest_lire "$1" DEPOT)" ;;
    *)   DEST_ERREUR=$(tail -n 4 <<< "$DEST_ERREUR") ;;
  esac
  return "$code"
}

# ------------------------------------------------------------------- réglages --
dest_ajouter() {
  local d="${1:-}" type="${2:-}" hote="" utilisateur="" chemin="" port=22 adresse="" compartiment="" region="" depot acces="" secret=""
  valider_dest "$d"; shift 2 || die "usage : hostkit destination ajouter <nom> sftp|s3 ..."
  [[ "$type" == sftp || "$type" == s3 ]] || die "type inconnu : '$type' (sftp ou s3)"
  while (( $# )); do
    [[ -n "${2:-}" ]] || die "$1 attend une valeur"
    case "$type $1" in
      "sftp --hote")        hote="$2" ;;
      "sftp --utilisateur") utilisateur="$2" ;;
      "sftp --port")        port="$2" ;;
      "s3 --adresse")       adresse="${2%/}" ;;
      "s3 --compartiment")  compartiment="$2" ;;
      "s3 --region")        region="$2" ;;
      *" --chemin")         chemin="${2%/}" ;;
      *) die "option inconnue pour $type : $1" ;;
    esac
    shift 2
  done
  command -v restic >/dev/null || die "restic n'est pas installé : relance install.sh"
  ! dest_existe "$d" || die "la destination '$d' existe déjà (hostkit destination retirer $d)"
  [[ -z "$chemin" || ( "$chemin" =~ ^[A-Za-z0-9._/-]+$ && ! "$chemin" =~ (^|/)\.\.(/|$) ) ]] || die "chemin invalide : '$chemin'"

  if [[ "$type" == sftp ]]; then
    [[ "$hote" =~ ^[A-Za-z0-9][A-Za-z0-9.-]*$ ]] || die "indique --hote (nom ou adresse IP)"
    [[ "$utilisateur" =~ ^[A-Za-z0-9_][A-Za-z0-9._-]*$ ]] || die "indique --utilisateur"
    [[ -n "$chemin" ]] || die "indique --chemin (dossier de destination)"
    valider_port "$port"
    depot="sftp:$utilisateur@$hote:$chemin/$(hostname -s)"
  else
    [[ "$adresse" =~ ^https?://[A-Za-z0-9.-]+(:[0-9]+)?$ ]] || die "indique --adresse (ex. https://s3.fr-par.scw.cloud)"
    [[ "$compartiment" =~ ^[a-z0-9][a-z0-9.-]+$ ]] || die "indique --compartiment (le « bucket »)"
    [[ -z "$region" || "$region" =~ ^[a-z0-9-]+$ ]] || die "région invalide"
    depot="s3:$adresse/$compartiment/${chemin:+${chemin#/}/}$(hostname -s)"
    if [[ -t 0 ]]; then
      read -r -s -p "Clé d'accès S3 (rien ne s'affiche ; vide : plus tard) : " acces; echo
      read -r -s -p "Clé secrète S3 : " secret; echo
    fi
  fi

  sudo install -d -m 700 "$DEST_DIR"
  if ! sudo test -s "$DEST_CLE"; then
    openssl rand -base64 33 | ecrire_root 600 "$DEST_CLE" || die "création de la clé impossible"
  fi
  {
    printf 'TYPE=%s\nDEPOT=%s\n' "$type" "$depot"
    if [[ "$type" == sftp ]]; then printf 'PORT=%s\n' "$port"
    else printf 'REGION=%s\nCLE_ACCES=%s\nCLE_SECRETE=%s\n' "$region" "$acces" "$secret"; fi
  } | ecrire_root 600 "$DEST_DIR/$d.conf" || die "écriture de la destination impossible"

  if [[ "$type" == sftp ]]; then
    sudo rm -f "$DEST_DIR/${d}_ed25519" "$DEST_DIR/${d}_ed25519.pub"
    sudo ssh-keygen -q -t ed25519 -N '' -C "hostkit-$(hostname -s)" -f "$DEST_DIR/${d}_ed25519"
    vert "Destination '$d' enregistrée. Il reste 3 étapes :"
    echo
    echo "1. Dépose la clé SSH de ce serveur sur $hote, pour qu'il accepte la connexion :"
    echo
    echo "     sudo cat $DEST_DIR/${d}_ed25519.pub > ~/cle-$d.pub"
    echo "     cd ~ && sftp$([[ "$port" == 22 ]] || echo " -P $port") $utilisateur@$hote"
    echo
    echo "   Le mot de passe demandé est celui du compte '$utilisateur'. Puis, à l'invite sftp> :"
    echo
    echo "     cd home                      (Synology seulement)"
    echo "     mkdir .ssh"
    echo "     put cle-$d.pub .ssh/authorized_keys"
    echo "     chmod 700 .ssh"
    echo "     chmod 600 .ssh/authorized_keys"
    echo "     bye"
    echo
    echo "   'put' remplace les clés déjà présentes : utilise un compte réservé à ce serveur."
    echo "   Préparation du NAS et dépannage : docs/sauvegardes.md"
    etape_tester 2 "$d"
    etape_cle 3
  elif [[ -z "$acces" || -z "$secret" ]]; then
    vert "Destination '$d' enregistrée. Il reste 3 étapes :"
    echo
    echo "1. Complète CLE_ACCES et CLE_SECRETE toi-même, en SSH :"
    echo
    echo "     sudo nano $DEST_DIR/$d.conf"
    etape_tester 2 "$d"
    etape_cle 3
  else
    vert "Destination '$d' enregistrée. Il reste 2 étapes :"
    etape_tester 1 "$d"
    etape_cle 2
  fi
}

etape_tester() { printf '\n%s. Vérifie la connexion :\n\n     hostkit destination tester %s\n' "$1" "$2"; }

etape_cle() {
  echo
  rouge "$1. Mets la clé de chiffrement à l'abri, dans ton gestionnaire de mots de passe :"
  rouge "   sans elle, les copies sont illisibles. Elle est secrète : ne la mets pas avec les copies."
  echo
  echo "     sudo cat $DEST_CLE"
  echo
  echo "   À lancer toi-même en SSH, pas dans une session Claude. Déjà fait pour ce serveur ? Rien à refaire."
  echo
}

dest_tester() {
  local d="$1" code=0 sortie
  exiger_dest "$d"
  info "Connexion à '$d'"
  controler_dest "$d" || code=$?
  if (( code == 10 )); then
    info "Premier usage : création du dépôt chiffré"
    if ! sortie=$(en_restic "$d" init 2>&1); then
      rouge "$(tail -n 4 <<< "$sortie")"
      if grep -qi 'permission denied' <<< "$sortie"; then
        die "connexion réussie, mais ce compte ne peut pas écrire dans le dossier choisi : vérifie que le dossier existe et que le compte y a accès en lecture et écriture"
      fi
      die "création du dépôt impossible"
    fi
  elif (( code != 0 )); then
    rouge "$DEST_ERREUR"; die "destination '$d' inutilisable"
  fi
  en_restic "$d" unlock >/dev/null 2>&1 || true
  en_restic "$d" check >/dev/null || die "le dépôt de '$d' est abîmé (restic check)"
  vert "Destination '$d' prête"
}

# Vérifie une liste de destinations et l'affiche séparée par des virgules
dest_choix() {
  local d
  if [[ "$*" == "aucune" ]]; then echo aucune; return 0; fi
  for d in "$@"; do exiger_dest "$d"; done
  (IFS=,; echo "$*")
}

dest_site() {
  local nom="${1:-}" choix; shift || true
  valider_nom "$nom"
  [[ -f "$(conf_file "$nom")" ]] || die "projet '$nom' inconnu"
  (( $# )) || die "indique une ou plusieurs destinations, 'defaut' ou 'aucune'"
  if [[ "$*" == "defaut" ]]; then choix=""; else choix=$(dest_choix "$@") || exit 1; fi
  conf_set "$nom" DESTINATIONS "$choix"
  choix=$(dest_du_site "$nom" | paste -sd' ')
  if [[ -z "$choix" ]]; then vert "'$nom' n'est pas copié hors du serveur"; return 0; fi
  vert "'$nom' sera copié chaque nuit vers : $choix (tout de suite : hostkit sauvegarde $nom)"
  a_sauvegarder "$nom" || rouge "Rien à copier pour l'instant : '$nom' n'a ni base, ni SAUVEGARDER= dans son .hostkit"
  activer_sauvegarde_nuit
}

dest_defaut() {
  local choix
  (( $# )) || die "indique une ou plusieurs destinations, ou 'aucune'"
  choix=$(dest_choix "$@") || exit 1
  conf_set "$DEST_CONF" DEFAUT "$choix"
  if [[ "$choix" == aucune ]]; then vert "Par défaut, les projets ne sont pas copiés hors du serveur"; return 0; fi
  vert "Par défaut, les projets seront copiés chaque nuit vers : ${choix//,/ }"
  activer_sauvegarde_nuit
}

# En dev, la sauvegarde de nuit n'existe pas tant qu'aucune destination n'est choisie
activer_sauvegarde_nuit() {
  local u
  [[ ! -f /etc/systemd/system/hostkit-sauvegarde.timer ]] || return 0
  for u in service timer; do
    rendre "systemd/hostkit-sauvegarde.$u" UTILISATEUR="$ADMIN_USER" | ecrire_root 644 "/etc/systemd/system/hostkit-sauvegarde.$u"
  done
  sudo systemctl daemon-reload
  sudo systemctl enable --now hostkit-sauvegarde.timer >/dev/null 2>&1
  info "Sauvegarde automatique activée, chaque nuit"
}

dest_retirer() {
  local d="$1" f nom utilisent=""
  exiger_dest "$d"
  if [[ ",$(conf_get "$DEST_CONF" DEFAUT)," == *",$d,"* ]]; then utilisent="(choix par défaut) "; fi
  for f in "$CONF_DIR"/*.env; do
    nom=$(basename "$f" .env)
    if [[ ",$(conf_get "$nom" DESTINATIONS)," == *",$d,"* ]]; then utilisent+="$nom "; fi
  done
  [[ -z "$utilisent" ]] || die "'$d' est encore utilisée par : $utilisent"
  sudo rm -f "$DEST_DIR/$d.conf" "$DEST_DIR/${d}_ed25519" "$DEST_DIR/${d}_ed25519.pub"
  rm -f "$DEST_ETAT"/*".$d"
  vert "Destination '$d' retirée. Les copies déjà envoyées y restent, ainsi que la clé de chiffrement ici."
}

dest_afficher() {
  local d f nom
  if [[ -z "$(dest_liste)" ]]; then
    info "Aucune destination. Pour en ajouter une : hostkit destination ajouter <nom> sftp|s3 ..."; return 0
  fi
  printf '%-16s %-6s %s\n' DESTINATION TYPE ADRESSE
  while IFS= read -r d; do printf '%-16s %-6s %s\n' "$d" "$(dest_lire "$d" TYPE)" "$(dest_lire "$d" DEPOT)"; done < <(dest_liste)
  echo; echo "Par défaut : $(conf_get "$DEST_CONF" DEFAUT | sed 's/,/ /g' | grep . || echo aucune)"
  echo; printf '%-16s %-24s %s\n' PROJET DESTINATIONS "DERNIER ENVOI"
  for f in "$CONF_DIR"/*.env; do
    nom=$(basename "$f" .env)
    [[ "$nom" != _* ]] && a_sauvegarder "$nom" || continue
    if [[ -z "$(dest_du_site "$nom")" ]]; then printf '%-16s %-24s %s\n' "$nom" aucune -; continue; fi
    while IFS= read -r d; do
      printf '%-16s %-24s %s\n' "$nom" "$d" \
        "$(if [[ -f "$DEST_ETAT/$nom.$d" ]]; then date -d "@$(<"$DEST_ETAT/$nom.$d")" '+%d/%m/%Y %H:%M'; else echo jamais; fi)"
    done < <(dest_du_site "$nom")
  done
}

# ---------------------------------------------------------------------- envoi --
# Une destination en panne n'est essayée qu'une fois par passage, pas une fois par site
declare -gA DEST_PANNES=()

# envoyer <site> : copie sa dernière sauvegarde locale vers chacune de ses destinations
envoyer() {
  local nom="$1" d date_base date_fichiers date_fiche date temp="/var/backups/hostkit/envoi/$1" echecs=0 sortie
  [[ -n "$(dest_du_site "$nom")" ]] || return 0
  date_base=$(dates_bases "$nom" | head -n 1); date_fichiers=$(dates_fichiers "$nom" | head -n 1)
  date_fiche=$(dates_fiches "$nom" | head -n 1)
  date=$(printf '%s\n%s\n%s\n' "$date_base" "$date_fichiers" "$date_fiche" | sort | tail -n 1)
  [[ -n "$date" ]] || return 0

  # Chemins toujours identiques d'un envoi à l'autre, et base non compressée : restic ne transmet
  # alors que les différences. Les fichiers sont des liens physiques, sans place supplémentaire.
  sudo rm -rf "$temp"; sudo install -d -m 700 /var/backups/hostkit/envoi "$temp"
  if [[ -n "$date_base" ]]; then
    # shellcheck disable=SC2016
    sudo bash -c 'set -euo pipefail; umask 077; zcat "$1.sql.gz" > "$2/base.sql"; [ ! -f "$1.env" ] || cp "$1.env" "$2/env"' \
      bash "$SAUVEGARDES_BASES/$nom/$date_base" "$temp" || { sudo rm -rf "$temp"; rouge "préparation de l'envoi impossible"; return 1; }
  elif d=$(sudo find "$SAUVEGARDES_BASES/$nom" -name '*.env' 2>/dev/null | sort | tail -n 1) && [[ -n "$d" ]]; then sudo cp "$d" "$temp/env"; fi
  if [[ -n "$date_fiche" ]]; then
    sudo cp "$SAUVEGARDES_BASES/$nom/$date_fiche.fiche" "$temp/fiche" || { sudo rm -rf "$temp"; rouge "préparation de l'envoi impossible"; return 1; }
  fi
  if [[ -n "$date_fichiers" ]]; then sudo cp -al "$SAUVEGARDES_FICHIERS/$nom/$date_fichiers" "$temp/fichiers" || { sudo rm -rf "$temp"; rouge "préparation de l'envoi impossible"; return 1; }; fi

  mkdir -p "$DEST_ETAT"
  while IFS= read -r d; do
    if ! dest_existe "$d"; then rouge "'$nom' : destination '$d' inconnue"; echecs=1; continue; fi
    if [[ -n "${DEST_PANNES[$d]:-}" ]] || ! controler_dest "$d"; then
      [[ -n "${DEST_PANNES[$d]:-}" ]] || { DEST_PANNES[$d]=1; rouge "Destination '$d' : $DEST_ERREUR"; }
      rouge "'$nom' n'a pas été envoyé vers '$d'"; echecs=1; continue
    fi
    en_restic "$d" unlock </dev/null >/dev/null 2>&1 || true
    if sortie=$(RESTIC_DANS="$temp" en_restic "$d" backup . --quiet --ignore-ctime --group-by host,tags \
          --host "$(hostname -s)" --tag "$nom" --time "${date:0:4}-${date:4:2}-${date:6:2} ${date:9:2}:${date:11:2}:${date:13:2}" </dev/null 2>&1); then
      date +%s > "$DEST_ETAT/$nom.$d"
      info "Copie envoyée : $nom vers '$d'"
      en_restic "$d" forget --quiet --tag "$nom" --group-by host,tags "${DEST_GARDER[@]}" </dev/null >/dev/null 2>&1 \
        || rouge "'$d' : ménage des anciennes copies impossible"
    else
      rouge "Envoi de '$nom' vers '$d' impossible :"; tail -n 4 <<< "$sortie" >&2; echecs=1
    fi
  done < <(dest_du_site "$nom")
  sudo rm -rf "$temp"
  return "$echecs"
}

# Une fois par semaine : libère la place des copies supprimées et contrôle les dépôts
entretenir_destinations() {
  local d marque echecs=0
  mkdir -p "$DEST_ETAT"
  while IFS= read -r d; do
    marque="$DEST_ETAT/_entretien.$d"
    if [[ -n "$(find "$marque" -mtime -7 2>/dev/null)" ]]; then continue; fi
    # Destination enregistrée mais jamais utilisée : rien à entretenir
    if ! compgen -G "$DEST_ETAT/*.$d" >/dev/null; then continue; fi
    if [[ -z "${DEST_PANNES[$d]:-}" ]] && controler_dest "$d" && en_restic "$d" prune --quiet </dev/null >/dev/null && en_restic "$d" check --quiet </dev/null >/dev/null; then touch "$marque"
    else rouge "Contrôle de la destination '$d' en échec"; echecs=1; fi
  done < <(dest_liste)
  return "$echecs"
}

# --------------------------------------------------------------- récupération --
# Serveurs qui ont des copies dans une destination, un par ligne
# shellcheck disable=SC2016
dest_serveurs() {
  sudo bash -c '
    set -euo pipefail
    dir=$1 d=$2
    lire() { sed -n "s/^$1=//p" "$dir/$d.conf" | tail -n 1; }
    depot=$(lire DEPOT); base=${depot%/*}
    if [ "$(lire TYPE)" = sftp ]; then
      base=${base#sftp:}; code=0
      sortie=$(echo "ls -1 ${base#*:}/*/config" | sftp -q -b - -P "$(lire PORT)" -i "$dir/${d}_ed25519" -o IdentitiesOnly=yes \
        -o LogLevel=ERROR -o ConnectTimeout=20 -o StrictHostKeyChecking=accept-new -o UserKnownHostsFile="$dir/known_hosts" \
        "${base%%:*}" 2>&1) || code=$?
      if [ "$code" != 0 ] && ! grep -q "not found" <<< "$sortie"; then echo "$sortie" >&2; exit 1; fi
      sed -n "/^sftp>/d; s#^.*/\([^/]*\)/config\$#\1#p" <<< "$sortie"
    else
      base=${base#s3:}; hote=$(cut -d/ -f1-3 <<< "$base"); seau=$(cut -d/ -f4 <<< "$base"); chemin=$(cut -s -d/ -f5- <<< "$base")
      region=$(lire REGION); prefixe=${chemin:+$chemin/}
      sortie=$(printf "user = \"%s:%s\"\n" "$(lire CLE_ACCES)" "$(lire CLE_SECRETE)" \
        | curl --config - -sS --fail --max-time 60 --aws-sigv4 "aws:amz:${region:-us-east-1}:s3" \
          "$hote/$seau?delimiter=%2F&list-type=2&prefix=${prefixe//\//%2F}")
      { grep -oE "<CommonPrefixes>[^C]*<Prefix>[^<]+" <<< "$(tr -d "\n" <<< "$sortie" | sed "s/<CommonPrefixes>/\n&/g")" || true; } \
        | sed "s#.*<Prefix>##; s#/\$##; s#.*/##"
    fi' bash "$DEST_DIR" "$1" | { grep -E '^[A-Za-z0-9][A-Za-z0-9-]*$' || true; } | sort -u
}

# choisir <question> <ligne>... : numéro choisi dans CHOIX (à partir de 0). Entrée seule : abandon.
choisir() {
  local question="$1" i=0 rep l; shift
  echo >&2
  for l in "$@"; do i=$((i + 1)); printf '  %2d. %s\n' "$i" "$l" >&2; done
  echo >&2
  while true; do
    read -r -p "$question (1 à $#, Entrée pour abandonner) : " rep || rep=""
    [[ -n "$rep" ]] || die "abandonné, rien n'a été modifié"
    if [[ "$rep" =~ ^[0-9]{1,4}$ ]] && (( 10#$rep >= 1 && 10#$rep <= $# )); then CHOIX=$((10#$rep - 1)); return 0; fi
    rouge "Réponse invalide : '$rep'"
  done
}

# Ouvre le dépôt d'un autre serveur (ou d'un ancien serveur du même nom) : demande sa clé au besoin.
# Une clé qui n'ouvre rien n'est pas gardée.
ouvrir_serveur() {
  local d="$1" serveur="$2" cle code
  RESTIC_DEPOT=$(dest_lire "$d" DEPOT); RESTIC_DEPOT="${RESTIC_DEPOT%/*}/$serveur"
  RESTIC_CLE="$DEST_DIR/cle-$serveur"
  if [[ "${PROFIL:-}" == "dev" ]]; then
    rouge "Attention : ce serveur est un serveur de développement. Si '$serveur' est en production, arrête-toi ici :"
    rouge "sa clé de chiffrement resterait sur ce serveur et ouvrirait toutes ses copies, mots de passe compris."
  fi
  for _ in 1 2 3; do
    if ! sudo test -s "$RESTIC_CLE"; then
      [[ -t 0 ]] || die "il faut la clé de chiffrement de '$serveur'. Lance cette commande toi-même en SSH : elle te sera demandée."
      read -r -s -p "Clé de chiffrement de '$serveur' (rien ne s'affiche) : " cle; echo
      [[ -n "$cle" ]] || die "abandonné, rien n'a été modifié"
      printf '%s\n' "$cle" | ecrire_root 600 "$RESTIC_CLE"
    fi
    code=0; controler_dest "$d" || code=$?
    case "$code" in
      0)  return 0 ;;
      12) rouge "Cette clé n'ouvre pas les copies de '$serveur'"; sudo rm -f "$RESTIC_CLE" ;;
      10) sudo rm -f "$RESTIC_CLE"; die "aucune copie du serveur '$serveur' dans '$d'" ;;
      *)  rouge "$DEST_ERREUR"; die "destination '$d' inutilisable" ;;
    esac
    [[ -t 0 ]] || break
  done
  die "clé de chiffrement refusée"
}

# Copies du dépôt ouvert : <identifiant> <projet> <date>, la plus récente d'abord
dest_copies() {
  en_restic "$1" snapshots --json </dev/null \
    | jq -r '.[] | [.short_id, (.tags[0] // ""), (.time | gsub("[-+T:]"; "") | .[0:14])] | @tsv' \
    | sed -E 's/\t([0-9]{8})([0-9]{6})$/\t\1-\2/' | sort -t$'\t' -k3,3r
}

# Choisit le serveur et ouvre ses copies. Utilise et remplit les variables de l'appelant :
# d, nom, serveur, moi, copies, suite, RESTIC_DEPOT, RESTIC_CLE, CHOIX. Échoue après avoir affiché la
# liste, quand personne n'est là pour choisir.
dest_ouvrir() {
  local commande="$1" code=0 liste noms=() lignes=() n
  moi=$(hostname -s)
  [[ -z "$serveur" || "$serveur" =~ ^[A-Za-z0-9][A-Za-z0-9-]*$ ]] || die "--serveur attend un nom de serveur"

  # 1. Celui-ci s'il a des copies du projet demandé, sinon au choix
  if [[ -z "$serveur" && -n "$nom" ]]; then
    controler_dest "$d" || code=$?
    if (( code == 0 )); then
      copies=$(dest_copies "$d") || die "lecture de '$d' impossible"
      if awk -F'\t' -v n="$nom" '$2 == n {f = 1} END {exit !f}' <<< "$copies"; then serveur="$moi"; fi
    elif (( code != 10 && code != 12 )); then
      rouge "$DEST_ERREUR"; die "destination '$d' inutilisable"
    fi
  fi
  if [[ -z "$serveur" ]]; then
    liste=$(dest_serveurs "$d") || die "lecture de '$d' impossible"
    [[ -n "$liste" ]] || die "aucune copie dans '$d'"
    mapfile -t noms <<< "$liste"
    if (( ${#noms[@]} > 1 )) || [[ "${noms[0]}" != "$moi" ]]; then
      for n in "${noms[@]}"; do lignes+=("$n$([[ "$n" != "$moi" ]] || echo ' (nom de ce serveur)')"); done
      echo "Serveurs qui ont des copies dans '$d' :"
      if [[ ! -t 0 ]]; then
        printf '  %s\n' "${lignes[@]}"
        echo; echo "Ensuite : hostkit destination $commande $d ${nom:+$nom }--serveur <nom>"
        return 1
      fi
      choisir "Quel serveur" "${lignes[@]}"
    fi
    serveur="${noms[CHOIX]}"; copies=""
  fi

  # 2. L'ouvrir : avec la clé d'ici pour ses propres copies, sinon avec celle de l'autre serveur
  if [[ -z "$copies" ]]; then
    code=0
    if [[ "$serveur" == "$moi" ]]; then controler_dest "$d" || code=$?; else code=12; fi
    case "$code" in
      0)  ;;
      12) ouvrir_serveur "$d" "$serveur" ;;
      10) die "aucune copie de ce serveur dans '$d'" ;;
      *)  rouge "$DEST_ERREUR"; die "destination '$d' inutilisable" ;;
    esac
    copies=$(dest_copies "$d") || die "lecture de '$d' impossible"
  fi
  [[ -n "$copies" ]] || die "aucune copie du serveur '$serveur' dans '$d'"
  suite=""; [[ "$serveur" == "$moi" ]] || suite=" --serveur $serveur"
}

# copie_locale <projet> <date> : cette sauvegarde est-elle déjà sur le serveur ?
copie_locale() {
  sudo test -e "$SAUVEGARDES_BASES/$1/$2.sql.gz" || sudo test -e "$SAUVEGARDES_FICHIERS/$1/$2" || sudo test -e "$SAUVEGARDES_BASES/$1/$2.fiche"
}

# telecharger_copie <destination> <identifiant> <projet> <date> : la range parmi les sauvegardes locales
telecharger_copie() {
  local d="$1" id="$2" nom="$3" date="$4" temp="/var/backups/hostkit/reception/$3"
  sudo rm -rf "$temp"; sudo install -d -m 700 /var/backups/hostkit/reception "$temp"
  info "Téléchargement et vérification"
  en_restic "$d" restore "$id" --quiet --verify --target "$temp" </dev/null >/dev/null || { sudo rm -rf "$temp"; die "récupération impossible"; }
  sudo install -d -m 700 "$SAUVEGARDES_BASES/$nom" "$SAUVEGARDES_FICHIERS" "$SAUVEGARDES_FICHIERS/$nom"
  # shellcheck disable=SC2016
  sudo bash -c 'set -euo pipefail; umask 077
    if [ -f "$1/env" ]; then cp "$1/env" "$2.env"; fi
    if [ -f "$1/fiche" ]; then cp "$1/fiche" "$2.fiche"; fi
    if [ -d "$1/fichiers" ]; then mv "$1/fichiers" "$3"; fi
    if [ -f "$1/base.sql" ]; then gzip < "$1/base.sql" > "$2.partiel"; mv "$2.partiel" "$2.sql.gz"; fi' \
    bash "$temp" "$SAUVEGARDES_BASES/$nom/$date" "$SAUVEGARDES_FICHIERS/$nom/$date" || die "rangement de la copie impossible"
  sudo rm -rf "$temp"
  vert "Copie du $(date_lisible "$date") récupérée"
  if [[ "${PROFIL:-}" == "dev" ]] && sudo grep -qx 'PROFIL=prod' "$SAUVEGARDES_BASES/$nom/$date.fiche" 2>/dev/null; then
    rouge "Attention : cette copie contient de vraies données de production (clients, tâches et mails en attente)."
    rouge "Elle ne devrait pas être utilisée sur un serveur de développement."
  fi
}

# Rapatrie une copie parmi les sauvegardes locales ; 'hostkit restaurer' fait le reste.
# Ce qui n'est pas précisé (serveur, projet, copie) est proposé dans une liste.
dest_recuperer() {
  local d="${1:-}" nom="" date="" serveur="" moi="" copies="" suite="" liste id noms=() lignes=() dates=() n
  local RESTIC_DEPOT="" RESTIC_CLE="" CHOIX=0
  exiger_dest "$d"; shift
  while (( $# )); do
    case "$1" in
      --serveur) serveur="${2:-}"; [[ -n "$serveur" ]] || die "--serveur attend un nom de serveur"; shift 2 ;;
      -*) die "option inconnue : $1" ;;
      *)  if [[ -z "$nom" ]]; then nom="$1"; else date="$1"; fi; shift ;;
    esac
  done
  [[ -z "$nom" ]] || valider_nom "$nom"
  [[ -z "$date" || "$date" =~ $FORMAT_DATE ]] || die "copie invalide : '$date'"
  dest_ouvrir recuperer || return 0

  # Le projet
  if [[ -z "$nom" ]]; then
    lignes=()
    mapfile -t noms < <(cut -f2 <<< "$copies" | grep -E '^[a-z0-9][a-z0-9-]{0,39}$' | sort -u)
    for n in "${noms[@]}"; do
      lignes+=("$(printf '%-24s dernière copie : %s' "$n" "$(date_lisible "$(awk -F'\t' -v n="$n" '$2 == n {print $3; exit}' <<< "$copies")")")")
    done
    echo "Projets copiés par '$serveur' :"
    if [[ ! -t 0 ]]; then
      printf '  %s\n' "${lignes[@]}"; echo; echo "Ensuite : hostkit destination recuperer $d <projet>$suite"; return 0
    fi
    choisir "Quel projet" "${lignes[@]}"; nom="${noms[CHOIX]}"; valider_nom "$nom"
  fi
  liste=$(awk -F'\t' -v n="$nom" '$2 == n {print $1 "\t" $3}' <<< "$copies")
  [[ -n "$liste" ]] || die "aucune copie de '$nom' par '$serveur' dans '$d'"

  # La copie
  if [[ -z "$date" ]]; then
    mapfile -t dates < <(cut -f2 <<< "$liste")
    if [[ ! -t 0 ]]; then
      printf '%-18s %s\n' DATE COPIE
      for n in "${dates[@]}"; do printf '%-18s %s\n' "$(date_lisible "$n")" "$n"; done
      echo; echo "Pour en rapatrier une : hostkit destination recuperer $d $nom <COPIE>$suite"
      return 0
    fi
    lignes=(); for n in "${dates[@]}"; do lignes+=("$(date_lisible "$n")"); done
    echo "Copies de '$nom' :"
    choisir "Quelle copie" "${lignes[@]}"; date="${dates[CHOIX]}"
  fi
  id=$(awk -F'\t' -v d="$date" '$2 == d {print $1; exit}' <<< "$liste")
  [[ -n "$id" ]] || die "copie introuvable : $date"
  if copie_locale "$nom" "$date"; then
    vert "Cette copie est déjà sur le serveur, rien à télécharger"
    echo "Pour la remettre en place : hostkit restaurer $nom $date"
    return 0
  fi

  telecharger_copie "$d" "$id" "$nom" "$date"
  if [[ ! -f "$(conf_file "$nom")" ]]; then
    echo "Le projet '$nom' n'est pas installé ici. Pour le réinstaller avec ses données :"
    echo "  hostkit destination reconstruire $d $nom$suite"
    return 0
  fi
  echo "Pour la remettre en place : hostkit restaurer $nom $date"
}

cmd_destination() {
  local action="${1:-liste}"; shift || true
  prerequis
  shopt -s nullglob
  case "$action" in
    liste)     dest_afficher ;;
    ajouter)   verrou; dest_ajouter "$@" ;;
    tester)    verrou; dest_tester "${1:-}" ;;
    site)      verrou; dest_site "$@" ;;
    defaut)    verrou; dest_defaut "$@" ;;
    retirer)   verrou; dest_retirer "${1:-}" ;;
    recuperer) verrou; dest_recuperer "$@" ;;
    reconstruire) verrou; dest_reconstruire "$@" ;;
    *) die "action inconnue : $action (liste, ajouter, tester, site, defaut, retirer, recuperer, reconstruire)" ;;
  esac
}
