# shellcheck shell=bash
# Alertes par mail, avec le serveur SMTP choisi par l'utilisateur. Chargé par bin/hostkit après lib/page.sh.
# Les problèmes signalés sont ceux de la page d'état (page/fonctions.php), même si elle n'est pas installée.
#
#   /etc/hostkit/alertes.conf              réservé à root : SERVEUR PORT CHIFFREMENT UTILISATEUR MOTDEPASSE DE A
#   ~/.local/state/hostkit/alertes.json    problèmes déjà signalés

ALERTES_CONF="/etc/hostkit/alertes.conf"
ALERTES_MEMOIRE="$HOME/.local/state/hostkit/alertes.json"

alertes_lire() { sudo sed -n "s/^$1=//p" "$ALERTES_CONF" 2>/dev/null | tail -n 1; }
alertes_configurees() { sudo test -f "$ALERTES_CONF"; }
alertes_actives() { systemctl is-enabled --quiet hostkit-alertes.timer 2>/dev/null; }
exiger_alertes() { alertes_configurees || die "configure d'abord l'envoi : hostkit alertes configurer ..."; }
adresse_mail() { [[ "$1" =~ ^[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)+$ ]]; }

# Envoie le message reçu sur l'entrée standard. Le mot de passe passe de fichier à curl par un tube :
# jamais en argument ni à l'écran.
# shellcheck disable=SC2016
alertes_envoyer() {
  sudo bash -c '
    set -euo pipefail
    conf=$1 nom=$2
    lire() { sed -n "s/^$1=//p" "$conf" | tail -n 1; }
    proteger() { sed "s/[\\\\\"]/\\\\&/g"; }
    t=$(mktemp); trap "rm -f \"$t\"" EXIT; cat > "$t"
    IFS=, read -r -a a <<< "$(lire A)"
    options=(--silent --show-error --max-time 60 --upload-file "$t" --mail-from "$(lire DE)")
    for d in "${a[@]}"; do options+=(--mail-rcpt "$d"); done
    case "$(lire CHIFFREMENT)" in
      tls)      url=smtps ;;
      starttls) url=smtp; options+=(--ssl-reqd) ;;
      *)        url=smtp ;;
    esac
    if [ -n "$(lire UTILISATEUR)" ]; then
      printf "user = \"%s:%s\"\n" "$(lire UTILISATEUR | proteger)" "$(lire MOTDEPASSE | proteger)"
    fi | curl --config - "${options[@]}" "$url://$(lire SERVEUR):$(lire PORT)/$nom"' \
    bash "$ALERTES_CONF" "$(hostname -s)"
}

alertes_configurer() {
  local serveur="" port="" utilisateur="" de="" a="" chiffrement="" passe="" d adresses
  while (( $# )); do
    [[ -n "${2:-}" ]] || die "$1 attend une valeur"
    case "$1" in
      --serveur)     serveur="$2" ;;
      --port)        port="$2" ;;
      --utilisateur) utilisateur="$2" ;;
      --de)          de="$2" ;;
      --a)           a="${2// /}" ;;
      --chiffrement) chiffrement="$2" ;;
      *) die "option inconnue : $1" ;;
    esac
    shift 2
  done
  [[ "$serveur" =~ ^[A-Za-z0-9][A-Za-z0-9.-]*$ ]] || die "indique --serveur (ex. smtp.example.com)"
  port="${port:-587}"; valider_port "$port"
  if [[ -z "$chiffrement" ]]; then if [[ "$port" == 465 ]]; then chiffrement=tls; else chiffrement=starttls; fi; fi
  [[ "$chiffrement" =~ ^(starttls|tls|aucun)$ ]] || die "--chiffrement : starttls, tls ou aucun"
  [[ "$utilisateur" =~ ^[^:[:cntrl:]]*$ ]] || die "utilisateur invalide"
  [[ -z "$utilisateur" || "$chiffrement" != aucun ]] || die "sans chiffrement, le mot de passe circulerait en clair : refusé"
  if [[ -z "$de" ]] && adresse_mail "$utilisateur"; then de="$utilisateur"; fi
  adresse_mail "$de" || die "indique --de (adresse d'expédition)"
  IFS=, read -r -a adresses <<< "$a"
  (( ${#adresses[@]} )) || die "indique --a (une ou plusieurs adresses, séparées par des virgules)"
  for d in "${adresses[@]}"; do adresse_mail "$d" || die "adresse invalide : '$d'"; done

  if [[ -n "$utilisateur" && -t 0 ]]; then
    read -r -s -p "Mot de passe SMTP de '$utilisateur' (rien ne s'affiche ; vide : plus tard) : " passe; echo
  fi
  sudo install -d -m 755 /etc/hostkit
  printf 'SERVEUR=%s\nPORT=%s\nCHIFFREMENT=%s\nUTILISATEUR=%s\nMOTDEPASSE=%s\nDE=%s\nA=%s\n' \
    "$serveur" "$port" "$chiffrement" "$utilisateur" "$passe" "$de" "$a" \
    | ecrire_root 600 "$ALERTES_CONF" || die "écriture des réglages impossible"
  vert "Réglages d'envoi enregistrés"
  if [[ -n "$utilisateur" && -z "$passe" ]]; then
    echo "Complète MOTDEPASSE toi-même, en SSH : sudo nano $ALERTES_CONF"
  fi
  echo "Puis lance : hostkit alertes tester"
}

# Envoie un message d'essai, puis active la surveillance
alertes_tester() {
  local u sortie
  exiger_alertes
  [[ -z "$(alertes_lire UTILISATEUR)" ]] || sudo grep -q '^MOTDEPASSE=.' "$ALERTES_CONF" \
    || die "il manque le mot de passe. En SSH : sudo nano $ALERTES_CONF"
  info "Envoi d'un message d'essai à $(alertes_lire A)"
  if ! sortie=$(php "$HOSTKIT_DIR/lib/alertes.php" essai "$(hostname -s)" "$(alertes_lire DE)" "$(alertes_lire A)" "$(page_lien)" \
      | alertes_envoyer 2>&1); then
    rouge "$sortie"; die "envoi impossible"
  fi
  if ! alertes_actives; then
    for u in service timer; do
      rendre "systemd/hostkit-alertes.$u" UTILISATEUR="$ADMIN_USER" | ecrire_root 644 "/etc/systemd/system/hostkit-alertes.$u"
    done
    sudo systemctl daemon-reload
    sudo systemctl enable --now hostkit-alertes.timer >/dev/null 2>&1 || die "activation de la surveillance impossible"
  fi
  vert "Message accepté par le serveur de mail : vérifie qu'il est bien arrivé (regarde aussi les indésirables)"
  info "Le serveur est maintenant surveillé toutes les 10 minutes"
}

# Lancé par la minuterie
alertes_verifier() {
  local t code=0
  exiger_alertes
  mkdir -p "$(dirname "$ALERTES_MEMOIRE")"
  t=$(mktemp -d)
  { collecter_etat > "$t/etat.json" \
      && php "$HOSTKIT_DIR/lib/alertes.php" verifier "$t/etat.json" "$ALERTES_MEMOIRE" "$t/memoire.json" \
           "$(alertes_lire DE)" "$(alertes_lire A)" "$(page_lien)" > "$t/message"; } || { rm -rf "$t"; die "contrôle du serveur impossible"; }
  # La mémoire n'avance que si le message est parti : sinon il sera retenté dans 10 minutes
  if [[ -s "$t/message" ]]; then
    if alertes_envoyer < "$t/message"; then info "Alerte envoyée"; else code=1; fi
  fi
  if (( code == 0 )); then mv "$t/memoire.json" "$ALERTES_MEMOIRE"; fi
  rm -rf "$t"
  (( code == 0 )) || die "envoi de l'alerte impossible"
}

alertes_desactiver() {
  sudo systemctl disable --now hostkit-alertes.timer >/dev/null 2>&1 || true
  sudo rm -f /etc/systemd/system/hostkit-alertes.{service,timer} "$ALERTES_CONF"
  sudo systemctl daemon-reload
  rm -f "$ALERTES_MEMOIRE"
  vert "Alertes désactivées, réglages d'envoi effacés"
}

alertes_afficher() {
  if ! alertes_configurees; then info "Pas d'alerte par mail. Pour en recevoir : hostkit alertes configurer ..."; return 0; fi
  echo "Serveur     : $(alertes_lire SERVEUR):$(alertes_lire PORT) ($(alertes_lire CHIFFREMENT))"
  echo "Expéditeur  : $(alertes_lire DE)"
  echo "Destinataire: $(alertes_lire A)"
  if alertes_actives; then echo "Surveillance: active, toutes les 10 minutes"
  else echo "Surveillance: pas encore active (hostkit alertes tester)"; fi
}

cmd_alertes() {
  local action="${1:-etat}"; shift || true
  prerequis
  case "$action" in
    etat)       alertes_afficher ;;
    configurer) verrou; alertes_configurer "$@" ;;
    tester)     verrou; alertes_tester ;;
    verifier)   alertes_verifier ;;
    desactiver) verrou; alertes_desactiver ;;
    *) die "action inconnue : $action (configurer, tester, desactiver)" ;;
  esac
}
