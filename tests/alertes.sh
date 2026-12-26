#!/usr/bin/env bash
# Vérifie quand une alerte part, et ce qu'elle contient. Aucun mail n'est envoyé.
set -euo pipefail
HOSTKIT_DIR="$(dirname "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")")"
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
echecs=0
"$HOSTKIT_DIR/tests/page.sh" --exemple | jq -c '.redemarrer=false | .projets |= map(select(.nom == "blog")) | .projets[0].acces="protege"' > "$T/sain.json"

# passage <filtre jq> : un contrôle du serveur ; affiche le message lisible, ou "rien"
passage() {
  jq -c "$1" "$T/sain.json" > "$T/etat.json"
  php -d display_errors=1 "$HOSTKIT_DIR/lib/alertes.php" verifier "$T/etat.json" "$T/memoire.json" "$T/suivante.json" \
    moi@example.com a@example.com,b@example.com https://etat.example.com > "$T/message"
  mv "$T/suivante.json" "$T/memoire.json"
  if [[ -s "$T/message" ]]; then
    php -r '[$e,$c]=explode("\r\n\r\n",file_get_contents($argv[1]),2); echo iconv_mime_decode_headers($e)["Subject"],"\n",quoted_printable_decode($c);' "$T/message"
  else echo rien; fi
}
# essai <titre> <texte attendu> <filtre jq>
essai() {
  local r; r=$(passage "$3")
  if grep -qF -- "$2" <<< "$r"; then echo "ok     $1"; else echo "ÉCHEC  $1 : $r"; echecs=1; fi
}
vieillir() { jq -c '.dernier -= 90000' "$T/memoire.json" > "$T/m"; mv "$T/m" "$T/memoire.json"; }

panne='.projets[0].code="500"'
essai "serveur sain" rien .
essai "problème vu une fois : on attend" rien "$panne"
essai "passager : jamais signalé" rien .
essai "premier passage" rien "$panne"
essai "confirmé" "1 nouveau problème" "$panne"
grep -q 'To: a@example.com, b@example.com' "$T/message" && echo "ok     plusieurs destinataires" || { echo "ÉCHEC  destinataires"; echecs=1; }
if grep -qP '[^\x00-\x7F]' "$T/message"; then echo "ÉCHEC  message : caractères non codés"; echecs=1; else echo "ok     message codé proprement"; fi
essai "déjà signalé : pas de répétition" rien "$panne"
vieillir
essai "rappel après un jour" "Rappel : 1 problème en cours" "$panne"
essai "réglé" "Tout est rentré dans l'ordre" .
essai "réglé : dit une seule fois" rien .
passage '.disque.libre=9000000000' >/dev/null
essai "disque plein" "Disque presque plein : il reste" '.disque.libre=9000000000'
essai "disque : même problème si la valeur change" rien '.disque.libre=8500000000'
passage . >/dev/null
passage '.redemarrer=true' >/dev/null; passage '.redemarrer=true' >/dev/null; vieillir
essai "redémarrage à prévoir : pas de rappel" rien '.redemarrer=true'
passage . >/dev/null
passage '.pannes=["hostkit-alertes.service"]' >/dev/null
essai "l'échec d'envoi ne s'annonce pas lui-même" rien '.pannes=["hostkit-alertes.service"]'
passage '.projets[0].donnees_oubliees=["x\r\nBcc: z@example.com"]' >/dev/null
essai "nom de fichier piégé neutralisé" "x??Bcc: z@example.com" '.projets[0].donnees_oubliees=["x\r\nBcc: z@example.com"]'
exit "$echecs"
