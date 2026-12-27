# Connecter GitHub à un serveur de développement

Un jeton permet au serveur de lire tes dépôts privés et d'y pousser ton travail. Tu le crées une seule
fois, il sert à tous tes projets.

En **production**, il n'y a rien à faire ici : hostkit crée une clé par site privé
([guide](production.md)).

## 1. Crée le jeton

Ouvre [la page de création](https://github.com/settings/personal-access-tokens/new)
(*Settings > Developer settings > Personal access tokens > Fine-grained tokens*) et remplis :

| Champ | Valeur |
|---|---|
| Token name | le nom du serveur |
| Expiration | par exemple un an |
| Repository access | *Only select repositories*, puis tes projets |
| Permissions | *Repository permissions* : **Contents** sur **Read and write** |

*Metadata* s'ajoute tout seul. Clique sur **Generate token** et copie-le : GitHub ne l'affiche qu'une fois.

Si un projet a des fichiers dans `.github/workflows`, ajoute la permission **Workflows** (*Read and write*).

## 2. Donne-le à hostkit

L'installation le demande. Si tu as répondu « plus tard », relance-la dans le dossier de hostkit :

```bash
sudo ./install.sh
```

Colle le jeton (rien ne s'affiche, c'est normal). hostkit le vérifie auprès de GitHub, l'enregistre et
affiche sa date d'expiration. Il demande aussi le nom et l'adresse e-mail à inscrire dans tes commits.
L'adresse proposée est celle que GitHub fournit pour garder la tienne privée.

## 3. Récupère un projet

```bash
hostkit new blog --git https://github.com/moi/blog --web --db
```

Utilise l'adresse en `https://`. Le fichier `.env` n'est pas dans GitHub : il faut le créer.

## Ensuite

- **Ajouter un dépôt** : modifie le jeton sur GitHub (*Repository access*). Rien à changer sur le serveur.
- **`Repository not found` ou erreur 403** : le dépôt n'est pas dans la liste du jeton, ou la permission
  *Contents* manque.
- **Remplacer le jeton**, par exemple quand il a expiré : retire l'ancien, puis relance l'installation.
  ```bash
  printf 'protocol=https\nhost=github.com\n\n' | git credential-store erase
  sudo ./install.sh
  ```

## Sécurité

Le jeton est écrit en clair dans `~/.git-credentials`. Les sessions Claude et les sites de ce serveur de
développement peuvent le lire : limite-le aux dépôts utiles, et ne le colle jamais dans une conversation.
En cas de doute, supprime-le sur GitHub : il cesse aussitôt de fonctionner.
