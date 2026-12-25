# hostkit

Kit pour installer et gérer un serveur web Ubuntu piloté par Claude Code : une session Claude
(Remote Control) par projet, plus une session de management qui administre le serveur.

Il installe et configure Apache, PHP-FPM, MariaDB, Supervisor et, si besoin, la publication par
Cloudflare Tunnel protégée par Cloudflare Access.

## État

| Étape | Contenu | État |
|---|---|---|
| 1 | Commande `hostkit`, modèles, configuration, installation (profil dev) | fait, à essayer sur une Ubuntu neuve |
| 2 | Un utilisateur, un pool PHP et un utilisateur MariaDB par projet (profil prod) | à faire |
| 3 | Interface web d'administration | plan à écrire |

`install.sh` refuse le profil `prod` tant que l'étape 2 n'est pas faite.

## Installation

Prévu pour Ubuntu 26.04, dont les dépôts fournissent PHP 8.5.

```bash
git clone https://github.com/Jonathanb-74/hostkit
cd hostkit
./install.sh --dry-run                      # simulation, ne modifie rien
sudo ./install.sh --profil dev --user dev
```

Le script pose ses questions, puis affiche ce qui reste à faire à la main. Ensuite, avec
l'utilisateur administrateur :

```bash
claude auth login
hostkit new mgmt
```

Le script se relance sans risque. Il conserve `/etc/hostkit/hostkit.conf`, les secrets et les
fichiers Claude existants, et sauvegarde les fichiers système qu'il remplace dans
`/var/backups/hostkit`.

**Mise à jour de hostkit** : `git pull` dans le clone, puis `sudo ./install.sh`.

**Serveur qui utilise déjà `projet`** : l'installation s'arrête, sauf avec `--bascule`. L'état des
projets et les noms des sites et des services sont les mêmes, il n'y a rien à migrer.

## Fichiers installés

| Emplacement | Contenu |
|---|---|
| `/opt/hostkit` | code, propriété de root |
| `/usr/local/bin/hostkit`, `projet` | commande et alias de compatibilité |
| `/etc/hostkit/hostkit.conf` | configuration, sans secret (modèle : `config.example`) |
| `/etc/systemd/system/claude-rc@.service` | service d'une session Claude |
| `/etc/php/<version>/fpm/pool.d/<admin>.conf` | pool PHP-FPM |
| `/etc/apache2/sites-available/projet-<nom>.conf` | site d'un projet |
| `~/.config/claude-rc/<nom>.env` | état d'un projet |

## Commandes

| Commande | Effet |
|---|---|
| `hostkit new <nom> [--git <url>] [--web] [--db]` | crée un projet et sa session Claude |
| `hostkit list` / `status <nom>` / `logs <nom>` | état des projets |
| `hostkit attach <nom>` | ouvre la fenêtre de la session (Ctrl+B puis D pour sortir) |
| `hostkit restart <nom>` / `stop <nom>` | redémarre / arrête une session |
| `hostkit remove <nom>` | désactive session, site et publication ; garde le dossier et la base |
| `hostkit web <nom> [--root <dossier>] [--alias <domaine>] [--ws-proxy <port>]` | crée ou met à jour le site Apache |
| `hostkit web-off <nom>` | désactive le site |
| `hostkit db <nom>` | crée la base MariaDB |
| `hostkit tunnel <nom>` / `tunnel-off <nom>` | publie / retire de Cloudflare |
| `hostkit info [<nom>]` | résumé affiché au démarrage des sessions Claude |
| `hostkit setup` | met à jour le modèle de service |

Les modèles de `templates/supervisor/` (scheduler, worker, Reverb, démon PHP) ne sont pas encore
installés par une commande : ils servent de base à copier dans `/etc/supervisor/conf.d/`.

## Secrets

Aucun secret n'est versionné. `install.sh` les demande en saisie masquée et crée les fichiers en 600.

| Fichier | Propriétaire | Format |
|---|---|---|
| `~/.config/cloudflare/env` | administrateur | `CF_API_TOKEN=<jeton>` |
| `~/.my.cnf` | administrateur | section `[client]`, lignes `user=<nom>` et `password="<mot de passe>"` |
| `/etc/cloudflared/token` | root | jeton du tunnel, écrit par `hostkit tunnel` |

Droits du jeton API Cloudflare, limités au compte et à la zone utilisés :

- Compte : Cloudflare Tunnel (modification), Access : Apps and Policies (modification)
- Zone : Zone (lecture), DNS (modification)

La règle Access nommée dans `CF_POLICY` doit exister avant la première publication.

## Sécurité

- **L'administrateur a sudo sans mot de passe.** La session de management en a besoin pour les mises
  à jour et les redémarrages.
- **En profil dev, les sites tournent sous ce même administrateur.** Une faille dans un site donne
  donc accès à tout le serveur. N'y mets pas de site public : garde Cloudflare Access devant chaque
  publication. L'étape 2 séparera les sites de l'administrateur.
- Une publication est protégée par Access avant que son nom DNS soit créé.
- Le code installé appartient à root, et les jetons ne passent jamais en argument de commande.
- `claude/settings.json` refuse la lecture directe des fichiers de secrets et demande confirmation
  pour redémarrer, supprimer ou pousser du code. Cela évite les accidents, sans être une isolation :
  un administrateur peut toujours lire ces fichiers autrement.
- Le pare-feu n'est pas configuré par `install.sh`.

## Tests

```bash
tests/rendu.sh              # syntaxe et modèles
tests/rendu.sh --existant   # compare aussi avec la configuration du serveur
tests/confiance.sh          # réponse au menu de confiance de Claude Code
```
