# shellcheck shell=bash
# Sauvegarde des fichiers d'un projet qui ne sont ni dans git ni dans MariaDB : fichiers envoyés
# par les visiteurs, bases SQLite... Chargé par bin/hostkit après lib/prod.sh.
#
#   /var/backups/hostkit/fichiers/<nom>/<date>/   copie complète, à remettre telle quelle
#
# Un fichier inchangé d'une copie à l'autre n'est stocké qu'une fois (liens physiques).

SAUVEGARDES_FICHIERS="/var/backups/hostkit/fichiers"

# SAUVEGARDER= : 'aucune', ou un chemin relatif au projet
valider_chemin_sauvegarde() {
  [[ "$1" =~ ^[A-Za-z0-9_][A-Za-z0-9._/-]*$ && ! "$1" =~ (^|/)\.\.?(/|$) && "$1" != *//* ]]
}

# Lignes SAUVEGARDER= du .hostkit en service ('aucune' comprise)
sauvegarder_declare() {
  en_site "$1" git show HEAD:.hostkit 2>/dev/null | tr -d '\r' | sed -n 's/^SAUVEGARDER=//p' | sed 's#/$##'
}

# Chemins à copier, un par ligne
chemins_declares() {
  local c
  while IFS= read -r c; do
    if [[ -n "$c" && "$c" != "aucune" ]] && valider_chemin_sauvegarde "$c"; then printf '%s\n' "$c"; fi
  done < <(sauvegarder_declare "$1" || true)
}

# Ceux qui existent déjà : un dossier pas encore créé (aucun envoi pour l'instant) n'est pas une erreur
chemins_presents() {
  local c
  while IFS= read -r c; do
    if tester "$1" -e "$(dossier_projet "$1")/$c"; then printf '%s\n' "$c"; fi
  done < <(chemins_declares "$1")
}

# Tri de la liste des fichiers hors git (entrée standard) : retire ce qui se recrée tout seul,
# puis regroupe par dossier
trier_fichiers_hors_git() {
  { grep -vE \
      -e '^(vendor|node_modules|bootstrap/cache|storage/(framework|logs|fonts|debugbar)|storage/app/purifier|public/(build|storage|hot))(/|$)' \
      -e '^resources/js/(actions|routes|wayfinder)/' -e '^(composer\.lock|package-lock\.json)$' \
      -e '(^|/)(\.env[^/]*|\.phpunit[^/]*|\.idea|\.vscode|\.DS_Store|Thumbs\.db|livewire-tmp)(/|$)' \
      -e '\.log$' -e '-(wal|shm|journal)$' || true; } \
    | awk '{
        if (/\/$/) { sub(/\/$/, ""); n = split($0, p, "/"); s = p[1]; for (i = 2; i <= n && i <= 4; i++) s = s "/" p[i]; print s; next }
        d = $0; if (!sub(/\/[^\/]*$/, "", d)) { print; next }
        nb[d]++; un[d] = $0
      } END { for (d in nb) print (nb[d] > 1 ? d : un[d]) }' | sort -u
}

# Données présentes sur le serveur, absentes de git, et que le projet ne déclare pas.
# Rien si le projet a au moins une ligne SAUVEGARDER= : il sait ce qu'il fait.
donnees_oubliees() {
  local nom="$1" dossier; dossier=$(dossier_projet "$nom")
  tester "$nom" -d "$dossier/.git" || return 0
  [[ -z "$(sauvegarder_declare "$nom" || true)" ]] || return 0
  en_site "$nom" git ls-files --others --directory --no-empty-directory 2>/dev/null | trier_fichiers_hors_git
}

signaler_donnees() {
  local oubliees; oubliees=$(donnees_oubliees "$1") || return 0
  [[ -n "$oubliees" ]] || return 0
  rouge "Données peut-être jamais sauvegardées : $(paste -sd' ' <<< "$oubliees")"
  echo "  À déclarer dans le .hostkit du projet, une ligne par chemin : SAUVEGARDER=..."
}

# Copie sûre des bases SQLite, même pendant une écriture. Lancé sous le compte du projet.
# Arguments : dossier de sortie, puis chemins. Un fichier qui n'est pas une base est ignoré ici.
# shellcheck disable=SC2016
PHP_COPIE_SQLITE='
$sortie = $argv[1];
$bases = [];
foreach (array_slice($argv, 2) as $c) {
    if (is_link($c)) { continue; }
    $liste = is_dir($c) ? new RecursiveIteratorIterator(new RecursiveDirectoryIterator($c, FilesystemIterator::SKIP_DOTS)) : [new SplFileInfo($c)];
    foreach ($liste as $f) {
        if ($f->isFile() && ! $f->isLink() && $f->isReadable() && file_get_contents($f->getPathname(), false, null, 0, 16) === "SQLite format 3\0") {
            $bases[] = $f->getPathname();
        }
    }
}
foreach (array_unique($bases) as $b) {
    $copie = "$sortie/$b";
    if (! is_dir(dirname($copie))) { mkdir(dirname($copie), 0700, true); }
    $pdo = new PDO("sqlite:$b", null, null, [PDO::ATTR_ERRMODE => PDO::ERRMODE_EXCEPTION, PDO::ATTR_TIMEOUT => 30]);
    $pdo->exec("VACUUM INTO ".$pdo->quote($copie));
    chmod($copie, fileperms($b) & 0777);
    for ($d = dirname($b); $d !== "."; $d = dirname($d)) { chmod("$sortie/$d", fileperms($d) & 0777); }
    echo $b, "\n";
}'

# sauvegarder_fichiers <nom> [date] : copie les chemins déclarés par le projet
sauvegarder_fichiers() {
  local nom="$1" source compte temp c bases precedente dest dossier="$SAUVEGARDES_FICHIERS/$1" limite code=0
  local chemins=() sources=() exclus=() liens=()
  source=$(dossier_projet "$nom")
  while IFS= read -r c; do chemins+=("$c"); sources+=("env:$source/./$c"); done < <(chemins_presents "$nom")
  (( ${#chemins[@]} )) || return 0
  if est_site "$nom"; then compte=$(compte_site "$nom"); temp="$(racine_site "$nom")/tmp/hostkit-sqlite"
  else compte="$ADMIN_USER"; temp="$HOME/.cache/hostkit/sqlite-$nom"; fi

  en_site "$nom" rm -rf "$temp"
  en_site "$nom" mkdir -p -m 700 "$temp" || return 1
  bases=$(en_site "$nom" php -r "$PHP_COPIE_SQLITE" -- "$temp" "${chemins[@]}") \
    || { en_site "$nom" rm -rf "$temp"; rouge "Copie des bases SQLite de '$nom' impossible"; return 1; }
  while IFS= read -r c; do
    if [[ -n "$c" ]]; then exclus+=("--exclude=/$c" "--exclude=/$c-wal" "--exclude=/$c-shm" "--exclude=/$c-journal"); fi
  done <<< "$bases"

  sudo install -d -m 700 "$SAUVEGARDES_FICHIERS" "$dossier" || return 1
  precedente=$(sudo find "$dossier" -mindepth 1 -maxdepth 1 -type d -regextype posix-extended -regex '.*/[0-9]{8}-[0-9]{6}' -printf '%f\n' | sort | tail -n 1)
  [[ -z "$precedente" ]] || liens=("--link-dest=$dossier/$precedente")
  dest="$dossier/${2:-$(date +%Y%m%d-%H%M%S)}"
  # La lecture se fait sous le compte du projet : un lien piégé ne donne pas accès au reste du serveur.
  # 'env' tient la place du nom de machine attendu par rsync ; tout est local.
  # Code 24 : un fichier a disparu pendant la copie, ce qui est normal sur un site ouvert.
  sudo rsync -aR --rsh="sudo -n -u $compte" "${liens[@]}" "${exclus[@]}" "${sources[@]}" "$dest.partiel/" || code=$?
  if (( code == 24 )); then code=0; fi
  if (( code == 0 )) && [[ -n "$bases" ]]; then
    sudo rsync -a --rsh="sudo -n -u $compte" "env:$temp/" "$dest.partiel/" || code=$?
  fi
  en_site "$nom" rm -rf "$temp"
  if (( code )); then sudo rm -rf "$dest.partiel"; rouge "Sauvegarde des fichiers de '$nom' impossible"; return 1; fi
  # Mêmes droits que l'original, pour pouvoir tout remettre tel quel. Personne d'autre que root ne
  # peut lire la copie : le dossier parent lui est réservé.
  sudo chown --reference="$source" "$dest.partiel" && sudo chmod --reference="$source" "$dest.partiel" || return 1
  sudo mv -T "$dest.partiel" "$dest" || return 1

  # Anciennes copies, d'après leur nom (la date des fichiers est celle d'origine). La dernière reste toujours.
  limite=$(date -d "-$SAUVEGARDE_JOURS days" +%Y%m%d-%H%M%S)
  while IFS= read -r c; do
    if [[ "$c" =~ ^[0-9]{8}-[0-9]{6}$ && "$c" < "$limite" ]]; then sudo rm -rf "${dossier:?}/$c"; fi
  done < <(sudo find "$dossier" -mindepth 1 -maxdepth 1 -type d -printf '%f\n')
  info "Fichiers : $dest"
}
