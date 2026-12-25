# Serveur de production

En production, hostkit fait peu de choses : créer un site à partir de GitHub, puis le mettre à jour.
Le code se modifie sur ton serveur de développement, jamais ici.

Chaque site a son propre compte, son propre PHP et sa propre base. Un site ne peut pas lire les
fichiers des autres.

## Installer

Sur une Ubuntu 26.04 neuve, suis l'[installation](../README.md#installation) et choisis le profil
`prod`. Une seule session Claude est nécessaire : `mgmt`.

Le pare-feu est activé et n'autorise que SSH. Pour ouvrir aussi les sites depuis ton réseau local,
indique-le quand la question est posée, par exemple `192.168.1.0/24`.

## Ajouter un site

```bash
hostkit new blog --git https://github.com/moi/blog --web --db
```

- **Dépôt privé** : hostkit affiche une clé à coller dans GitHub, puis il suffit de relancer la même
  commande. Cette clé ne donne accès qu'à ce dépôt, en lecture.
- **Laravel** : le fichier `.env` est créé avec l'accès à la base. Complète le reste (e-mails, clés
  d'API) en SSH, puis lance `hostkit deploy blog --force` :
  ```bash
  sudo -u web-blog nano /srv/www/blog/site/.env
  ```
- **Première installation** : certains projets ont une commande à lancer une fois, par exemple
  `hostkit artisan blog db:seed --force`. Regarde leur README.
- **Tâches de fond Laravel** : si le site semble en avoir besoin, hostkit le signale après chaque mise à
  jour et donne la commande, par exemple `hostkit workers blog scheduler worker`. Il ne les lance pas
  seul : si tu déplaces un site, arrête d'abord celles de l'ancien serveur.

## Publier un site

Configure d'abord [Cloudflare](cloudflare.md), une seule fois. Ensuite :

```bash
hostkit tunnel blog                                    # avec page de connexion
hostkit tunnel blog --public                           # ouvert à tous
hostkit tunnel blog --public --domaine www.exemple.fr  # avec ton propre nom
hostkit tunnel-off blog                                # retirer de la publication
```

Le domaine doit être géré par le même compte Cloudflare, et ton jeton doit y avoir accès.

Pour un site Laravel, indique ensuite l'adresse publique dans son `.env` (`APP_URL=https://...`),
puis lance `hostkit deploy blog --force`.

Si le nom est déjà utilisé par un autre serveur, hostkit refuse et ne change rien.

## Mettre à jour un site

Demande à la session `mgmt` :

> Mets à jour le site blog.

Elle te montre ce qui va changer, attend ton accord, puis lance la mise à jour. En commandes :

```bash
hostkit deploy blog --verifier   # montre ce qui va changer
hostkit deploy blog              # met à jour
```

hostkit sauvegarde la base, met le site en maintenance, récupère le code, installe les dépendances,
met la base à jour et vérifie que le site répond.

**En cas d'erreur**, tout s'arrête et le site reste en maintenance. La cause est affichée, avec la
commande pour revenir au code précédent :

```bash
hostkit deploy blog --vers 1a2b3c4d5e
```

Cette commande ne restaure pas la base.

## Adapter la mise à jour à un projet

La plupart des projets n'ont besoin de rien. Pour une étape particulière, ajoute un fichier
`.hostkit` à la racine du dépôt :

```
# Commande à lancer après la mise à jour de la base (une ligne par commande)
APRES=php artisan db:seed --class=ProviderSeeder --force
# Page à vérifier à la fin
VERIFIER=/up
# Ne pas compiler le front sur le serveur
FRONT=non
```

## Sauvegardes

Les bases et les fichiers `.env` sont sauvegardés chaque nuit et avant chaque mise à jour, dans
`/var/backups/hostkit/bases`. Ils sont conservés 14 jours.

- **Les fichiers envoyés par les visiteurs ne sont pas inclus.**
- Ces sauvegardes sont sur le même serveur. Copie-les ailleurs, ou sauvegarde toute la machine.

Pour restaurer une base (cela remplace son contenu actuel) :

```bash
sudo sh -c 'zcat /var/backups/hostkit/bases/blog/DATE.sql.gz | mariadb blog'
```
