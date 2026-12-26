# Préparer un projet pour hostkit

Un projet peut contenir un fichier `.hostkit`, à la racine de son dépôt. Il dit à hostkit ce que ce
projet a de particulier. hostkit s'en sert en production, à l'installation et à chaque mise à jour.

## Le fichier `.hostkit`

```
# Tâches de fond nécessaires
TACHES=scheduler worker
# Une seule fois, à la première installation
PREMIERE_FOIS=php artisan db:seed --force
# À chaque mise à jour, après celle de la base
APRES=php artisan db:seed --class=ProviderSeeder --force
# Données à sauvegarder qui ne sont ni dans git ni dans MariaDB (une ligne par chemin)
SAUVEGARDER=public/uploads
SAUVEGARDER=storage/app/private
# Page à contrôler à la fin
VERIFIER=/up
# Ne pas compiler les styles et scripts sur le serveur
FRONT=non
```

Toutes les lignes sont facultatives. Une ligne inconnue arrête la mise à jour, avant toute modification.

| Ligne | Valeur | Sans cette ligne |
|---|---|---|
| `TACHES=` | `scheduler`, `worker` (ou `worker:2`, `worker:3`…), `reverb`, `demon:<script.php>` séparés par des espaces, ou `aucune` | hostkit essaie de deviner, pour Laravel seulement |
| `PREMIERE_FOIS=` | une commande ; la ligne peut être répétée | rien |
| `APRES=` | une commande ; la ligne peut être répétée | rien |
| `SAUVEGARDER=` | un dossier ou un fichier du projet, ou `aucune` ; la ligne peut être répétée | hostkit signale les données qu'il pense oubliées |
| `VERIFIER=` | un chemin qui commence par `/` | `/` |
| `FRONT=` | `oui` ou `non` | `oui` |

- **`TACHES`** : hostkit signale celles qui manquent, mais ne les lance pas sans toi. `demon` désigne un
  script PHP qui tourne en continu, par exemple `demon:bin/collecte.php`. Un seul par projet.
- **Plusieurs workers** : `worker:2` en lance deux, pour qu'une tâche longue ne bloque pas les autres
  (10 au maximum). Avant de dépasser un worker, règle `retry_after` dans `config/queue.php` au-dessus de
  la durée de la tâche la plus longue (son `$timeout`). Sinon, la même tâche peut être lancée deux fois.
- **`APRES`** : la commande est lancée à l'installation, puis à chaque mise à jour. Elle ne doit donc rien créer en double.
- **`SAUVEGARDER`** : convient aussi aux bases SQLite, copiées sans risque même pendant leur utilisation.
- **Les commandes** sont lancées avec bash, à la racine du projet, sans personne pour répondre à une
  question. Si l'une échoue, l'opération s'arrête.
- **`VERIFIER`** est contrôlée aussi à la première installation. Les paramètres sont acceptés
  (`/api.php?action=status`).
- **Aucun mot de passe** dans ce fichier : il est dans le dépôt.

## Ce que hostkit fait déjà

Ne le répète pas dans `.hostkit` :

- la sauvegarde de la base MariaDB et du `.env`, et la mise en maintenance pour Laravel ;
- `composer install` sans les outils de développement ;
- `npm ci` et `npm run build`, si le projet a un `package-lock.json` et un script `build` ;
- pour Laravel : la clé de l'application, `migrate`, `storage:link`, `optimize` et `queue:restart` ;
- le redémarrage de Reverb et du démon.

## Le prompt

À coller dans la session Claude du projet :

```text
Prépare ce projet pour être installé et mis à jour en production par hostkit.

hostkit fait déjà, à l'installation et à chaque mise à jour : sauvegarde de la base MariaDB et du .env,
maintenance, git, composer install --no-dev, npm ci et npm run build (si package-lock.json et un script
build existent) et, pour Laravel, key:generate si la clé est vide, migrate --force, storage:link,
optimize, queue:restart. Il redémarre aussi Reverb et le démon. Le site, ses tâches de fond et ses
commandes tournent sous un même compte, sans sudo. Les pages web n'accèdent qu'au dossier du projet et
à un dossier temporaire. Le worker a plus de 8 h pour finir sa tâche en cours avant d'être arrêté.

1. Lis le code et la documentation du projet pour trouver : les tâches planifiées, les files
   d'attente, le temps réel, les scripts qui tournent en continu, les données à charger à
   l'installation ou à chaque mise à jour, et la façon dont les styles et scripts sont compilés.
   Ne lis pas le fichier .env et n'affiche aucun secret.

2. Écris le fichier .hostkit à la racine. Une ligne CLE=valeur par réglage, commentaires sur leur
   propre ligne avec #. Seules ces lignes existent :
   TACHES=         scheduler, worker, reverb, demon:<script.php> séparés par des espaces, ou aucune.
                   Mets toujours cette ligne. Un seul démon possible, chemin relatif à la racine.
                   worker:2 lance deux workers (10 au maximum), seulement si une tâche longue bloquerait
                   les autres. Dans ce cas, vérifie que retry_after (config/queue.php) dépasse le plus
                   long $timeout des tâches, et que deux tâches peuvent tourner en même temps.
   PREMIERE_FOIS=  commande lancée une seule fois, à l'installation (ligne répétable), avant que
                   j'aie pu remplir la configuration de production
   APRES=          commande lancée à chaque mise à jour, après migrate (ligne répétable), et aussi à
                   l'installation, juste après PREMIERE_FOIS : ne mets pas la même dans les deux.
                   Elle doit pouvoir être relancée sans doublon ni écraser des données saisies.
   SAUVEGARDER=    dossier ou fichier à sauvegarder chaque nuit, chemin relatif à la racine (ligne
                   répétable), ou aucune. Mets toujours cette ligne. Liste tout ce qui serait perdu
                   si le serveur disparaissait et qui n'est ni dans git, ni dans MariaDB, ni dans le
                   .env : fichiers envoyés, documents produits, base SQLite, configuration à part.
                   Pas les caches ni ce qui se recrée tout seul.
   VERIFIER=       page à contrôler, si / répond normalement même quand le site est en panne. Elle
                   doit répondre 2xx, 3xx, 401 ou 403, y compris juste après l'installation.
   FRONT=non       seulement si hostkit lancerait une compilation inutile : les fichiers compilés
                   sont déjà dans le dépôt, et il y a un package-lock.json et un script build
   Les commandes sont lancées par bash à la racine du projet ; un échec arrête la mise à jour.
   N'y répète rien de ce que hostkit fait déjà. Aucune commande interactive, aucun secret.
   Vérifie chaque affirmation dans le code. En cas de doute, choisis le plus prudent et pose-moi la
   question à la fin.

3. Vérifie que .env.example contient toutes les variables que le projet utilise vraiment (pas celles
   des options de Laravel inutilisées). Garde les valeurs de développement, avec un commentaire pour
   celles à remplir en production, et sans vraie valeur secrète. Complète-le si besoin.
   Si le projet n'utilise pas de .env, n'en crée pas : dis-moi quel fichier remplir à la place.

4. Cherche ce qui poserait problème en production et explique-le-moi, sans le corriger :
   chemins absolus, fichiers écrits hors du projet, commandes qui demandent sudo, dépendances de
   développement utilisées en production, limites de durée des tâches longues, extensions PHP
   particulières, serveurs à joindre, pages sensibles sans connexion, documentation devenue fausse.
   Signale en premier les données qui resteraient sans sauvegarde.

5. Montre-moi le .hostkit, les changements de .env.example et tes remarques. Ne modifie rien d'autre.
   Attends mon accord avant de committer, puis avant de pousser.
```
