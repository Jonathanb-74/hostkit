# hostkit

Transforme un serveur Ubuntu en plateforme de développement web pilotée par
[Claude Code](https://code.claude.com), depuis ton navigateur ou ton téléphone.

- **Un projet = une session Claude**, toujours disponible, même après un redémarrage du serveur.
- **Un site web et une base de données** par projet, créés en une commande.
- **Une session de management** pour gérer les projets et le serveur en langage courant.
- **Une publication en ligne protégée** par une page de connexion, si tu as un domaine chez Cloudflare.

hostkit s'installe de deux façons :

- **Développement** : une session Claude par projet, pour coder.
- **[Production](docs/production.md)** : des sites isolés les uns des autres, mis à jour depuis GitHub.

> **Projet jeune.** Le mode production vient d'être ajouté : essaie-le d'abord sur une machine de test.
> N'ouvre pas au public un serveur installé en mode développement, ses sites ne sont pas isolés.

## Ce qu'il te faut

- un serveur ou une machine virtuelle **Ubuntu 26.04** neuve, avec un accès `sudo` ;
- un **abonnement Claude** qui donne accès à Claude Code ;
- facultatif : un **domaine géré par Cloudflare**, pour publier tes projets.

## Installation

**1. Télécharge hostkit et lance l'installation**

```bash
sudo apt install -y git
git clone https://github.com/Jonathanb-74/hostkit
cd hostkit
sudo ./install.sh
```

Réponds aux questions. En cas de doute, garde la valeur proposée. Pour un serveur de développement, prépare
d'abord ton [jeton GitHub](docs/github.md), si tes dépôts sont privés ou si tu veux y pousser ton travail.
Pour voir ce qui sera fait sans rien modifier : `./install.sh --dry-run`.

**2. Reconnecte-toi au serveur** avec l'utilisateur choisi pendant l'installation, puis connecte ton
compte Claude

```bash
claude auth login
```

**3. Démarre la session de management**

```bash
hostkit new mgmt
```

Ouvre [claude.ai/code](https://claude.ai/code) ou l'application Claude : la session `mgmt` t'attend.

## Utilisation

Le plus simple est de demander à la session `mgmt` :

> Crée un projet « blog » avec un site web et une base de données.

> Quels projets tournent en ce moment ?

> Y a-t-il des mises à jour à faire sur le serveur ?

Tu peux aussi utiliser les commandes :

| Pour | Commande |
|---|---|
| Créer un projet avec site et base | `hostkit new blog --web --db` |
| Partir d'un dépôt GitHub | `hostkit new blog --git https://github.com/moi/blog` |
| Voir tous les projets | `hostkit list` |
| Comprendre un problème | `hostkit status blog` |
| Redémarrer une session | `hostkit restart blog` |
| Redémarrer toutes les sessions | `hostkit restart --tous` |
| Publier en ligne | `hostkit tunnel blog` |
| Retirer de la publication | `hostkit tunnel-off blog` |
| Retirer un projet | `hostkit remove blog` |

`hostkit remove` garde toujours les fichiers et la base de données. `hostkit help` affiche toutes
les options.

**Voir un site depuis ton ordinateur** : un projet `blog` répond à l'adresse `http://blog.dev.local`.
Ajoute cette ligne au fichier `hosts` de ton ordinateur, avec l'adresse IP du serveur :

```
192.0.2.10   blog.dev.local
```

## Publier un projet

Suis d'abord le guide [Configurer Cloudflare](docs/cloudflare.md), une seule fois.
Ensuite, `hostkit tunnel blog` met le projet en ligne. Seules les personnes que tu as autorisées
peuvent l'ouvrir.

## Sécurité

- La session de management peut administrer tout le serveur : installer, mettre à jour, redémarrer.
  Elle te demande confirmation avant les actions importantes.
- Réserve ce serveur à hostkit, et protège bien ton compte Claude : il donne accès au serveur.
- Tes mots de passe et jetons restent sur le serveur, jamais dans ce dépôt.

## Voir l'état du serveur sur une page web

```bash
hostkit page           # installe la page
hostkit page publier   # la met en ligne, derrière la page de connexion Cloudflare
```

Elle montre les projets et leurs liens, les tâches de fond, les sauvegardes et ce qui demande ton
attention. Elle ne peut rien modifier. Sans publication, elle ne s'ouvre que depuis le serveur.

Son adresse est rappelée en bas de `hostkit list`.

Pour la retirer d'internet : `hostkit page retirer`. Pour la supprimer : `hostkit page desactiver`.

## Mettre à jour hostkit

Dans le dossier téléchargé à l'installation :

```bash
git pull
sudo ./install.sh
```

Tes réglages, tes projets et tes mots de passe sont conservés.
Les consignes de Claude (`CLAUDE.md` et `settings.json`) suivent la nouvelle version si tu ne les as pas
modifiées. Sinon, elles sont gardées et l'installation affiche les différences.

Les sessions ouvertes gardent les anciennes consignes. Pour les relancer, en SSH, quand Claude ne travaille
sur aucun projet :

```bash
hostkit restart --tous
```

Tout travail en cours dans une session est interrompu. Les sessions que tu avais arrêtées le restent, et les
sites, bases et tâches de fond ne sont pas touchés.

## En savoir plus

- [Connecter GitHub](docs/github.md)
- [Serveur de production](docs/production.md)
- [Préparer un projet pour hostkit](docs/projet.md)
- [Copier les sauvegardes hors du serveur](docs/sauvegardes.md)
- [Recevoir les alertes par mail](docs/alertes.md)
- [Configurer Cloudflare](docs/cloudflare.md)
- [Réglages, fichiers et dépannage](docs/reglages.md)

## À venir

- Actions depuis la page web : mettre à jour un site, lancer une sauvegarde.

## Licence

[MIT](LICENSE) : utilisation, modification et partage libres, sans garantie.
