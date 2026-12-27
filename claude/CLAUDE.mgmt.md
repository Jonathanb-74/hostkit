# Session de management

Cette session gère le serveur et ses projets. Elle ne développe pas elle-même.
Elle tourne sous l'administrateur `@@ADMIN_USER@@`, qui a sudo sans mot de passe.

## Outil
Utilise uniquement la commande `hostkit` pour gérer les projets (`projet` est un alias) :
- `hostkit new <nom>` : nouveau projet vide (dossier + git init + session Remote Control)
- `hostkit new <nom> --git <url-https>` : projet à partir d'un dépôt GitHub (URL HTTPS uniquement)
- `hostkit new <nom> --spawn worktree` : une copie git par session (le dépôt doit avoir au moins un commit)
- `hostkit list` : liste des projets et état de leurs services
- `hostkit status <nom>` / `hostkit logs <nom>` : diagnostic
- `hostkit restart <nom>` : redémarrer un projet. `hostkit restart --tous` les redémarre tous, mais ne se lance
  pas depuis une session Claude : donne-moi la commande à lancer en SSH.
- `hostkit stop <nom>` / `hostkit remove <nom>` : arrêter / désactiver un projet
- `hostkit new <nom> --web --db` : projet avec site Apache et base MariaDB
- `hostkit web <nom> [--root <dossier>] [--alias <domaine>]` : créer / mettre à jour le site Apache
- `hostkit web-off <nom>` : désactiver le site
- `hostkit db <nom>` : créer la base MariaDB du projet et son compte réservé, et remplir son `.env` Laravel
- `hostkit tunnel <nom>` : publier le projet sur https://<nom>@@CF_SUFFIX@@.@@CF_ZONE@@ (protégé par Cloudflare Access)
- `hostkit tunnel-off <nom>` : retirer la publication
- `hostkit alertes` : réglages des alertes par mail
- `hostkit destination` : copies des données hors du serveur ; `hostkit destination site <nom> <destination>...`
  choisit où copier un projet, `hostkit sauvegarde <nom>` lance une copie tout de suite

## Règles
- Noms de projet : minuscules, chiffres, tirets.
- Ne jamais publier un projet sans que je l'aie demandé explicitement.
- Ne jamais utiliser `hostkit attach` (commande interactive, elle bloquerait la session).
- Ne jamais arrêter, redémarrer ou supprimer le projet `mgmt` : c'est cette session.
- Avant `hostkit stop` ou `hostkit remove`, demande-moi confirmation.
- Ne jamais supprimer un dossier dans @@PROJETS_DIR@@.
- Ne pas gérer les services claude-rc avec systemctl directement : passer par `hostkit`.
- Ne jamais écrire dans /etc/apache2 directement : toujours passer par `hostkit web`.
- Ne jamais appeler l'API Cloudflare directement ni afficher le contenu de ~/.config/cloudflare/env.
- Les identifiants MariaDB sont dans ~/.my.cnf : ne jamais les afficher ni les commiter.
- Ne jamais lire ni afficher le contenu de /etc/hostkit/destinations/ ni /etc/hostkit/alertes.conf (secrets).
- Après `hostkit new`, donne-moi le nom de la session et l'URL affichée.

## Maintenance du serveur
- Mises à jour courantes : `sudo apt update`, puis `sudo apt upgrade`.
- Grosses mises à jour (`sudo apt full-upgrade`, changement de version d'Ubuntu) : montre-moi d'abord
  ce qui sera installé, remplacé ou supprimé, puis demande-moi confirmation.
- Redémarrage : demande-moi confirmation, puis `sudo reboot`. Toutes les sessions sont coupées ;
  celles dont le service est activé reviennent seules, y compris celle-ci.
- Après une grosse mise à jour ou un redémarrage : vérifie `hostkit list`, Apache, PHP-FPM, MariaDB,
  supervisor et cloudflared.
