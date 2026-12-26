#!/usr/bin/env bash
# Vérifie la page d'état avec de faux états de serveur : rien n'est installé ni modifié.
# tests/page.sh --exemple : écrit seulement un état d'exemple, avec des problèmes
set -euo pipefail
HOSTKIT_DIR="$(dirname "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")")"

# projet <nom> <filtre jq> : un site en bonne santé, modifié par le filtre
projet() {
  jq -nc --arg n "$1" '{nom:$n, type:"site", local:"http://\($n).prod.local", public:"https://\($n).example.net", acces:"protege",
    depot:"https://github.com/moi/\($n)", version:{commit:"1a2b3c4", sujet:"Ajoute la recherche", date:(now-86400|floor)},
    code:"200", session:null, php:"8.5", base:$n, taches:[], taches_manquantes:[], fichiers_declares:[], donnees_oubliees:[], copies:[], envois:{},
    sauvegardes:[{taille:2400000, date:(now-7200|floor)}, {taille:2300000, date:(now-93600|floor)}]} | '"$2"
}
# etat <filtre jq> : lit les projets sur l'entrée standard
etat() {
  jq -sc '{date:(now-120|floor), serveur:"srv-1", profil:"prod", systeme:"Ubuntu 26.04 LTS", fuseau:"Europe/Paris",
    demarrage:(now-900000|floor), memoire:{total:8000000000, libre:5000000000}, disque:{total:100000000000, libre:62000000000},
    paquets:4, redemarrer:false, pannes:[], sauvegarde_jours:14, projets:., anciennes_sauvegardes:{}} | '"$1"
}
exemple() {
  {
    projet blog '.acces="public" | .taches=[{nom:"scheduler",etat:"RUNNING"},{nom:"worker",etat:"RUNNING"}]'
    projet boutique '.code="503" | .taches=[{nom:"worker",etat:"FATAL"}] | .taches_manquantes=["scheduler"]'
    projet compta '.public=null | .acces=null | .sauvegardes[0].date-=200000 | .sauvegardes[1].date-=200000'
    projet vitrine '.base=null | .sauvegardes=[]'
  } | etat '.redemarrer=true | .anciennes_sauvegardes={"ancien":[{taille:52000,date:(now-500000|floor)}]}'
}
if [[ "${1:-}" == "--exemple" ]]; then exemple; exit 0; fi

T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
echecs=0
# essai <titre> <texte attendu> [texte interdit] : lit l'état sur l'entrée standard
essai() {
  local ok=1
  cat > "$T/etat.json"
  HOSTKIT_ETAT="$T/etat.json" php -d display_errors=1 -d error_reporting=-1 "$HOSTKIT_DIR/page/index.php" > "$T/page.html" || ok=0
  grep -qF -- "$2" "$T/page.html" || ok=0
  if [[ -n "${3:-}" ]] && grep -qF -- "$3" "$T/page.html"; then ok=0; fi
  if grep -qE '(Warning|Notice|Deprecated|Fatal error)' "$T/page.html"; then ok=0; grep -E 'Warning|Notice|Deprecated|Fatal' "$T/page.html"; fi
  if (( ok )); then echo "ok     $1"; else echo "ÉCHEC  $1"; echecs=1; fi
}

projet blog .                               | etat . | essai "tout va bien" "Tout va bien" "à vérifier"
exemple                                              | essai "exemple : cinq problèmes" "5 points à vérifier"
projet blog '.code="500"'                   | etat . | essai "erreur du site" "Le site renvoie une erreur (500)"
projet blog '.code="000"'                   | etat . | essai "site muet" "Le site ne répond pas"
projet blog '.sauvegardes=[]'               | etat . | essai "jamais sauvegardé" "jamais été sauvegardée"
projet blog '.sauvegardes=[] | .base=null'  | etat . | essai "sans base, pas d'alerte" "Tout va bien"
projet blog '.sauvegardes=[] | .taches_manquantes=["worker"]' | etat '.profil="dev"' | essai "dev : pas d'alerte de sauvegarde" "Tout va bien"
projet blog '.taches=[{nom:"worker",etat:"RUNNING"},{nom:"worker",etat:"RUNNING"}]' | etat . | essai "deux workers" "2 workers <span class=\"etat ok\">en marche" "à vérifier"
projet blog '.taches=[{nom:"worker",etat:"RUNNING"},{nom:"worker",etat:"FATAL"}]' | etat . | essai "un worker sur deux arrêté" "1 sur 2 à l&#039;arrêt"
projet blog '.taches_manquantes=["worker:2"]' | etat . | essai "deux workers à lancer" "semble nécessaire : 2 workers"
projet blog '.acces="public"'               | etat '.profil="dev"' | essai "dev : jamais ouvert à tous" "en ligne sans page de connexion"
projet blog '.acces="public"'               | etat . | essai "prod : site public normal" "Tout va bien"
projet blog .                               | etat '.disque.libre=9000000000' | essai "disque plein" "Disque presque plein"
projet blog .                               | etat '.pannes=["hostkit-sauvegarde.service"]' | essai "sauvegarde en échec" "sauvegarde automatique a échoué"
projet blog .                               | etat '.date-=3600' | essai "collecte arrêtée" "ne sont plus à jour"
projet blog '.version=null | .local=null | .code=null | .public=null | .acces=null | .depot=null' | etat . | essai "site vide" "non publié"
projet blog '.donnees_oubliees=["public/uploads"]' | etat . | essai "données oubliées" "jamais sauvegardées : public/uploads"
projet blog '.fichiers_declares=["data"]'   | etat . | essai "fichiers jamais copiés" "jamais été sauvegardés"
projet blog '.fichiers_declares=["data"] | .copies=[(now-7200|floor)]' | etat . | essai "fichiers copiés" "Tout va bien"
projet blog '.fichiers_declares=["data"] | .copies=[(now-200000|floor)]' | etat . | essai "copie trop ancienne" "sauvegarde des fichiers il y a 2 jours"
projet blog '.envois={nas:(now-7200|floor)}' | etat . | essai "copie envoyée" "Copie nas il y a 2 h" "à vérifier"
projet blog '.envois={nas:null}'            | etat . | essai "copie jamais envoyée" "Jamais copié vers « nas »"
projet blog '.envois={nas:(now-7200|floor), s3:(now-200000|floor)}' | etat '.profil="dev"' | essai "copie trop ancienne, en dev aussi" "copie vers « s3 » il y a 2 jours" "vers « nas »"
projet blog .                               | etat . | essai "sans copie ailleurs" "Sans copie hors de ce serveur : blog"
projet blog '.donnees_oubliees=["x"]'       | etat '.profil="dev"' | essai "dev : données oubliées sans alerte" "Tout va bien"
true                                        | etat . | essai "aucun projet" "Aucun projet"
projet blog '.version.sujet="<script>alert(1)</script>"' | etat . | essai "texte piégé neutralisé" "&lt;script&gt;" "<script"
projet blog '.depot="javascript:alert(1)"'  | etat . | essai "lien piégé neutralisé" "Dépôt" "javascript:"
echo 'abîmé'                                         | essai "état illisible" "Pas encore d'informations"
exit "$echecs"
