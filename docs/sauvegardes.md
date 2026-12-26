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

### SFTP, vers un NAS

Exemple avec un Synology à l'adresse `192.168.1.10`. Remplace l'adresse et les noms par les tiens.

**1. Préparer le NAS**, dans DSM :

1. *Utilisateur et groupe* : crée un compte réservé à ce serveur, par exemple `sauvegarde-hostkit`. Il n'a
   pas besoin d'être administrateur.
2. *Dossier partagé* : crée un dossier partagé `sauvegardes`. Ce doit être un dossier de premier niveau, pas
   un sous-dossier.
3. Dans les permissions de ce dossier, donne **Lecture/écriture** au compte. Mets les autres dossiers
   partagés sur **Aucun accès**.
4. *Utilisateur et groupe > Avancé* : active le service d'accueil de l'utilisateur (les dossiers personnels).
5. *Services de fichiers > FTP* : active SFTP. Le port est 22 par défaut.

**2. Déclarer la destination**, sur le serveur :

```bash
hostkit destination ajouter nas sftp --hote 192.168.1.10 --utilisateur sauvegarde-hostkit --chemin /sauvegardes
```

Le chemin est celui que voit le compte en SFTP : `/sauvegardes`, sans `/volume1`. Si le port n'est pas 22,
ajoute `--port <port>`.

**3. Déposer la clé du serveur sur le NAS.** Toujours sur le serveur, en SSH :

```bash
cd ~
sudo cat /etc/hostkit/destinations/nas_ed25519.pub > cle-nas.pub
sftp sauvegarde-hostkit@192.168.1.10
```

`nas` dans le nom du fichier est le nom de la destination. Avec un autre port : `sftp -P <port> ...`. Le mot
de passe demandé est celui du compte du NAS ; il ne servira qu'ici. À l'invite `sftp>` :

```
ls
```

Tu dois voir `home` et `sauvegardes`. S'il en manque un, reprends l'étape 1. Ensuite :

```
cd home
mkdir .ssh
put cle-nas.pub .ssh/authorized_keys
chmod 700 .ssh
chmod 600 .ssh/authorized_keys
bye
```

`put` remplace les clés déjà déposées sur ce compte : crée un compte par serveur. Le dossier `.ssh`
n'apparaît pas avec `ls`, c'est normal (`ls -la` le montre).

**4. Vérifier :**

```bash
hostkit destination tester nas
```

| Message | Cause probable |
|---|---|
| `Permission denied (publickey...)` | la clé n'est pas au bon endroit : reprends l'étape 3 |
| « ce compte ne peut pas écrire dans le dossier choisi » | dossier partagé absent, ou permissions manquantes : étape 1, points 2 et 3 |
| « pas de réponse » ou `Connection refused` | SFTP inactif, mauvaise adresse, mauvais port ou pare-feu |

Avec un autre NAS ou un serveur Linux, le principe est le même : un compte, un dossier où il peut écrire, et la
clé dans `~/.ssh/authorized_keys`.

### S3

```bash
hostkit destination ajouter cloud s3 --adresse https://s3.fr-par.scw.cloud --compartiment mes-sauvegardes --region fr-par
```

Lance cette commande toi-même en SSH : hostkit demande les identifiants sans les afficher. Crée des
identifiants limités à ce compartiment (le « bucket »).

Puis vérifie : `hostkit destination tester cloud`.

## 2. Mettre la clé de chiffrement à l'abri

Ce n'est pas la clé SSH déposée sur le NAS : celle-ci est secrète et sert à lire les copies.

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
hostkit destination recuperer nas
```

hostkit propose les projets, puis les copies : réponds par un numéro. La copie choisie revient sur le serveur,
sans rien remplacer. hostkit affiche alors la commande `hostkit restaurer` qui la remet en place.

Pour aller plus vite : `hostkit destination recuperer nas blog`.

## Tout reconstruire après la perte du serveur

Sur un serveur de production, chaque copie contient aussi la fiche du site : son dépôt GitHub, sa version de PHP,
ses noms de domaine et ses tâches de fond. hostkit peut donc réinstaller les sites tout seul.

1. Installe hostkit sur le nouveau serveur, avec le même fuseau horaire que l'ancien.
2. Ajoute la même destination (étape 1 de ce guide).
3. Lance, toi-même en SSH :

```bash
hostkit destination reconstruire nas
```

hostkit propose les serveurs qui ont des copies, puis leurs sites : un seul, ou tous. Pour chacun, il recrée le
site, reprend le code sur GitHub et remet le `.env`, la base et les fichiers de la dernière copie. Un site déjà
présent n'est jamais touché.

**Il te demandera :**

- la **clé de chiffrement** de l'ancien serveur : c'est la seule chose à avoir gardée ;
- si l'ancien serveur est bien arrêté. Sinon, les tâches de fond ne sont pas lancées, pour ne pas envoyer des
  mails en double ;
- pour chaque dépôt privé, d'ajouter une clé de déploiement sur GitHub. Il l'affiche et attend.

**Il te reste ensuite à :**

- ouvrir chaque site pour le vérifier ;
- le publier : hostkit rappelle l'adresse et la commande `hostkit tunnel` ;
- choisir les destinations de sauvegarde du nouveau serveur.

Si un site échoue, les autres continuent. Corrige, puis relance la même commande : elle reprend ce site du début.
Pour partir d'une copie plus ancienne : `hostkit destination reconstruire nas blog --copie 20270115-023412`.

Donne de préférence un autre nom au nouveau serveur. S'il porte le même, la reconstruction marche aussi, mais
pour envoyer de nouvelles copies il faut d'abord remettre l'ancienne clé dans `/etc/hostkit/destinations/cle`.

Sur un serveur de développement, recrée le projet avec `hostkit new`, puis récupère ses données comme ci-dessus.

## À savoir

- Le serveur peut effacer ses propres copies, donc un pirate qui le contrôle aussi. Active en plus les
  instantanés du NAS, ou la conservation des versions du stockage S3.
- N'utilise pas les copies d'un serveur de production sur un serveur de développement : vraies données, vrais
  mails en attente, et clé de chiffrement de la production au mauvais endroit. hostkit avertit, sans bloquer.
- `hostkit destination retirer nas` n'efface pas les copies déjà envoyées.
- Essaie une reconstruction de temps en temps sur une machine de test, en répondant que l'ancien serveur n'est
  pas arrêté : c'est la seule vraie vérification.
