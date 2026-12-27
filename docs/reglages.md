# Réglages, fichiers et dépannage

## Réglages

Ils sont dans `/etc/hostkit/hostkit.conf`. Chaque ligne est expliquée dans le fichier
(modèle : [config.example](../config.example)).

Après un changement, relance `sudo ./install.sh`, puis `hostkit web <projet>` pour chaque site concerné.

## Fuseau horaire

La première installation le demande et propose `Europe/Paris`. Les heures de sauvegarde et les dates des bases
en dépendent. Donne le même fuseau à un nouveau serveur qu'à celui qu'il remplace, avant d'y importer des
données.

Pour le changer plus tard : `sudo ./install.sh --fuseau Europe/Paris`. Attention, les dates déjà enregistrées
dans les bases peuvent alors s'afficher avec un décalage.

## Mots de passe et jetons

L'installation crée ces fichiers. Ne les partage pas et ne les ajoute jamais à un dépôt git.

| Fichier | Contenu |
|---|---|
| `~/.my.cnf` | accès à toutes les bases, pour toi et hostkit seulement |
| `~/.config/hostkit/bases/` | accès de chaque projet à sa propre base, en développement |
| `~/.git-credentials` | [jeton GitHub](github.md), en développement |
| `~/.config/cloudflare/env` | jeton Cloudflare |
| `/etc/hostkit/destinations/` | adresses et identifiants des [copies hors du serveur](sauvegardes.md), clé de chiffrement |
| `/etc/hostkit/alertes.conf` | réglages et mot de passe d'envoi des [alertes](alertes.md) |
| `/etc/cloudflared/token` | jeton du tunnel, créé par `hostkit tunnel` |

Pour les créer à la main, avec les droits `600` :

```ini
# ~/.my.cnf
[client]
user=dev
password="ton-mot-de-passe"
```

```bash
# ~/.config/cloudflare/env
CF_API_TOKEN=ton-jeton
```

## Bases de données en développement

`hostkit db blog` (ou `hostkit new blog --db`) crée la base `blog` et un compte `web_blog` qui n'accède qu'à elle
et à ses bases de test (`blog_test`, `blog_testing`…). Ainsi, une faille dans un projet n'ouvre pas les autres bases.

Pour Laravel, l'accès est mis dans le `.env` s'il n'en a pas encore. Si le `.env` a déjà un autre accès, hostkit
n'y touche pas. Pour passer un ancien projet sur son compte réservé :

```bash
hostkit db blog --env
```

Les données ne changent pas, et l'ancien `.env` est gardé dans `~/.config/hostkit/bases/`.
Relance ensuite les tâches de fond du projet, s'il en a.

## Où sont les fichiers

| Emplacement | Contenu |
|---|---|
| `~/projets/<projet>` | fichiers du projet |
| `/var/log/apache2/<projet>-error.log` | erreurs du site |
| `/var/backups/hostkit` | fichiers système remplacés par l'installation |
| `/opt/hostkit` | hostkit lui-même |

## Dépannage

- **La commande `claude` est introuvable** : déconnecte-toi du serveur, puis reconnecte-toi.
- **La session n'apparaît pas dans Claude** : `hostkit status <projet>` affiche la cause. Si Claude
  n'est pas connecté : `claude auth login`, puis `hostkit restart <projet>`.
- **Le site affiche une erreur** : `tail -n 50 /var/log/apache2/<projet>-error.log`
- **Le site ne s'ouvre pas depuis ton ordinateur** : vérifie la ligne ajoutée dans ton fichier
  `hosts` et l'adresse IP du serveur.
- **L'adresse publiée ne répond pas** : attends deux minutes, puis vérifie le tunnel avec
  `systemctl status cloudflared`.

## Tâches de fond Laravel

Le dossier [templates/supervisor](../templates/supervisor) contient des modèles pour le
planificateur, les files d'attente et Reverb. Le plus simple est de demander à la session `mgmt` de
les mettre en place pour ton projet.

## Remplacer l'ancienne commande `projet`

Sur un serveur qui utilise déjà `projet`, lance `sudo ./install.sh --bascule`. Les projets sont
conservés, et `projet` continue de fonctionner comme alias de `hostkit`.

## Tester une modification de hostkit

```bash
tests/rendu.sh
tests/confiance.sh
tests/github.sh
tests/bases.sh
tests/consignes.sh
tests/sessions.sh
tests/taches.sh
tests/page.sh
tests/fichiers.sh
tests/destinations.sh
tests/alertes.sh
tests/reconstruction.sh
tests/apache.sh
tests/cloudflare.sh
```
