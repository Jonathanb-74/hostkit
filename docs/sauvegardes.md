# Copier les sauvegardes hors du serveur

hostkit envoie les sauvegardes vers une ou plusieurs **destinations** : un NAS ou un autre serveur par
SFTP, ou un stockage S3 (Scaleway, OVH, Backblaze, Amazon...). Tu définis une destination une fois, puis
chaque projet choisit la ou les siennes. Plusieurs projets peuvent utiliser la même.

- Les copies sont chiffrées avant de quitter le serveur.
- Seul ce qui a changé est envoyé.
- Chaque destination garde, par projet, 14 copies quotidiennes, 8 hebdomadaires et 6 mensuelles.

Une copie ne protège que si elle est **sur une autre machine**. Si ton serveur est une machine virtuelle
hébergée par ton NAS, une copie sur ce même NAS disparaîtrait avec lui : choisis S3 ou un autre appareil.

## 1. Ajouter une destination

### SFTP

```bash
hostkit destination ajouter nas sftp --hote 192.168.1.10 --utilisateur sauvegardes --chemin /sauvegardes
```

hostkit affiche une clé SSH, à ajouter au fichier `~/.ssh/authorized_keys` du compte sur le NAS.
Utilise un compte réservé aux sauvegardes, avec accès à ce seul dossier.

Sur un **Synology** (étapes à vérifier selon ta version de DSM) :

1. crée le compte et un dossier partagé `sauvegardes`, avec accès en lecture et écriture ;
2. active SFTP dans *Panneau de configuration > Services de fichiers > FTP* ;
3. active les dossiers personnels dans *Utilisateur et groupe > Avancé* ;
4. dépose la clé dans le dossier personnel du compte : `.ssh/authorized_keys`.

Le chemin est celui que voit le compte en SFTP : `/sauvegardes`, sans `/volume1`.

### S3

```bash
hostkit destination ajouter cloud s3 --adresse https://s3.fr-par.scw.cloud --compartiment mes-sauvegardes --region fr-par
```

Lance cette commande toi-même en SSH : hostkit demande les identifiants sans les afficher. Crée des
identifiants limités à ce compartiment (le « bucket »).

### Vérifier

```bash
hostkit destination tester nas
```

## 2. Mettre la clé de chiffrement à l'abri

**Sans cette clé, les copies sont illisibles.** Il y en a une par serveur. En SSH, et jamais dans une
session Claude :

```bash
sudo cat /etc/hostkit/destinations/cle
```

Range-la dans ton gestionnaire de mots de passe, avec le nom du serveur.

## 3. Choisir pour chaque projet

```bash
hostkit destination defaut nas              # pour tous les projets sans choix particulier
hostkit destination site blog nas cloud     # deux destinations pour celui-ci
hostkit destination site essai aucune       # pas de copie
hostkit destination site blog defaut        # revient au choix par défaut
hostkit destination                         # montre les choix et le dernier envoi
```

L'envoi a lieu chaque nuit, et tout de suite avec `hostkit sauvegarde blog`. Sur un serveur de
développement, seuls les projets qui ont une destination sont sauvegardés la nuit.

Sont copiés la base, le `.env` et ce que le projet déclare avec `SAUVEGARDER=` dans son
[`.hostkit`](projet.md). Le code reste dans GitHub. La page d'état signale une copie de plus de 26 heures.

## Récupérer une copie

```bash
hostkit destination recuperer nas blog                    # liste les copies
hostkit destination recuperer nas blog 20270115-023412    # la rapporte sur le serveur
hostkit restaurer blog 20270115-023412                    # la remet en place
```

### Après la perte du serveur

Sur le nouveau serveur, installe hostkit et les sites, puis ajoute la même destination. Il faut le nom de
l'ancien serveur et sa clé de chiffrement, que hostkit demande sans l'afficher (en SSH) :

```bash
hostkit destination recuperer nas blog --serveur ancien-serveur
```

Donne de préférence un autre nom au nouveau serveur. S'il porte le même, replace d'abord l'ancienne clé
dans `/etc/hostkit/destinations/cle`.

## À savoir

- Le serveur peut effacer ses propres copies, donc un pirate qui le contrôle aussi. Active en plus les
  instantanés du NAS, ou la conservation des versions du stockage S3.
- `hostkit destination retirer nas` n'efface pas les copies déjà envoyées.
- Essaie une récupération de temps en temps : c'est la seule vraie vérification.
