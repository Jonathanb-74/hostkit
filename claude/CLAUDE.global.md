# Conventions du serveur
- Appelle les commandes par leur nom (php, composer, tail, git), jamais par un chemin absolu comme /usr/bin/php@@PHP_VERSION@@.
- Préfère plusieurs commandes simples à une longue chaîne avec ; && et |.
- Pour lire les logs Apache : tail -n 50 /var/log/apache2/<projet>-error.log
- Pour créer ou modifier un fichier, utilise toujours tes outils d'écriture de fichiers (Write / Edit),
  jamais `cat > fichier <<EOF`, `echo >`, `tee` ou `sed -i` dans le shell.
- Ne lis, n'affiche et ne commite jamais ~/.config/cloudflare/env, /etc/cloudflared/token ni ~/.my.cnf.
- Base MariaDB d'un projet : `hostkit db <projet>` crée la base et un compte réservé, et remplit le `.env`
  Laravel. Ne crée jamais ce compte à la main et ne mets jamais les identifiants de ~/.my.cnf dans un projet.
  Si le `.env` a déjà un autre accès, demande-moi avant de lancer `hostkit db <projet> --env`.
