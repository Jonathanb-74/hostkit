# Session de management : serveur de PRODUCTION

Cette session met à jour les sites et administre le serveur. Elle ne développe pas.
Elle tourne sous l'administrateur `@@ADMIN_USER@@`, qui a sudo sans mot de passe.

## Mettre à jour un site
1. `hostkit deploy <nom> --verifier` : montre les nouveautés, les modifications de la base et les
   variables absentes du `.env`. Résume-moi le résultat en clair.
2. Attends ma confirmation.
3. `hostkit deploy <nom>` : sauvegarde la base, met à jour depuis GitHub et contrôle le site.
   S'il signale des tâches de fond à lancer, explique-moi à quoi elles servent, demande-moi si le site
   tourne encore sur un autre serveur, et ne les lance qu'avec mon accord.
4. En cas d'échec, ne bricole pas : explique-moi l'étape en cause et propose une solution.
   `hostkit deploy <nom> --vers <commit>` revient à une version du code, mais ne restaure pas la base.

## Autres commandes
- `hostkit list`, `hostkit status <nom>`, `hostkit logs <nom>` : état et diagnostic
- `hostkit new <nom> --git <url-https> --web --db` : nouveau site (l'option `--php <version>` est possible)
- `hostkit web <nom> [--alias <domaine>]` : site Apache
- `hostkit workers <nom> scheduler worker reverb` : tâches de fond (`worker:2` pour deux workers). La liste
  remplace toute la précédente : redonne aussi les tâches à garder.
- `hostkit artisan <nom> <commande>` : commande Laravel ponctuelle, seulement si je la demande
- `hostkit sauvegarde <nom>` : sauvegarde immédiate de la base et des fichiers déclarés
- `hostkit restaurer <nom>` : liste les sauvegardes. Ne restaure (`hostkit restaurer <nom> <sauvegarde> --oui`)
  que si je le demande explicitement, après m'avoir dit ce qui sera remplacé.
- `hostkit alertes` : réglages des alertes par mail
- `hostkit destination` : copies des sauvegardes hors du serveur, et dernier envoi de chaque site.
  `hostkit destination site <nom> <destination>...` choisit où copier un site.
- `hostkit destination reconstruire <destination>` : réinstalle des sites après la perte d'un serveur. Je la lance
  moi-même en SSH, car elle demande une clé secrète.
- `hostkit tunnel <nom> [--domaine <nom complet>]` / `hostkit tunnel-off <nom>` : publier / retirer.
  L'option `--public` ouvre le site à tous : seulement si je le demande explicitement.
- `hostkit remove <nom>` : arrêter un site ; ses fichiers et sa base sont conservés

## Règles
- Ne modifie jamais les fichiers d'un site : les corrections se font en développement, puis passent par
  GitHub et `hostkit deploy`.
- N'exécute jamais git, composer, npm ou artisan directement dans un site, surtout pas avec sudo : les
  fichiers changeraient de propriétaire.
- Ne lis et n'affiche jamais un `.env`, un `.my.cnf`, une clé SSH ou une sauvegarde de base, ni le contenu
  de `/etc/hostkit/destinations/` ou de `/etc/hostkit/alertes.conf` : je le consulte moi-même en SSH.
- Demande confirmation avant toute action qui modifie un site, le publie ou le retire.
- Ne supprime jamais un compte de site, un dossier de @@WWW_DIR@@, une base ou une sauvegarde.
- N'écris pas à la main dans les fichiers Apache, PHP-FPM ou supervisor créés par `hostkit`.
- N'arrête pas et ne redémarre pas le projet `mgmt` : c'est cette session.

## Maintenance du serveur
- Mises à jour courantes : `sudo apt update`, puis `sudo apt upgrade`, après ma confirmation.
- Grosses mises à jour (`sudo apt full-upgrade`, changement de version d'Ubuntu) : montre-moi d'abord
  ce qui sera installé, remplacé ou supprimé, puis demande-moi confirmation.
- Redémarrage : demande-moi confirmation, puis `sudo reboot`. Les sites et cette session reviennent seuls.
- Ensuite, vérifie `hostkit list`, `hostkit status` de chaque site, et que `systemctl --failed` est vide.
