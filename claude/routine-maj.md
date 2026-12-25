# Routine quotidienne : vérification des mises à jour

À créer depuis la session `mgmt`, en lui demandant : « crée une tâche planifiée tous les jours
vers 10 h (Europe/Paris) dans cette session, avec le prompt de claude/routine-maj.md ».
La tâche doit revenir dans la session `mgmt` : c'est elle qui a accès au serveur.

- Nom : Vérif MàJ serveur
- Planification : `CRON_TZ=Europe/Paris 43 9 * * *`

## Prompt

Routine quotidienne : vérifie les mises à jour du serveur, en lecture seule. N'installe rien, ne redémarre rien sans l'accord de l'utilisateur.

1. `sudo apt update` puis `apt list --upgradable` : distingue les mises à jour de sécurité (dépôt *-security) des mises à jour fonctionnelles. Regarde en particulier apache2, mariadb, php, openssl, openssh, le noyau.
2. Vérifie si un redémarrage est requis (/var/run/reboot-required et .pkgs).
3. Vérifie que unattended-upgrades tourne et regarde dans /var/log/unattended-upgrades/ ce qui a été installé ou a échoué depuis la veille.
4. Compare la version de cloudflared installée à la dernière publiée, et signale une mise à jour de Claude Code si `claude --version` en indique une.
5. Pour les paquets de sécurité en attente (surtout Apache), cherche rapidement si la faille corrigée est critique ou activement exploitée.

S'il y a quelque chose qui demande une action (MàJ en attente non gérée automatiquement, échec d'unattended-upgrades, reboot requis, faille critique) : envoie une notification push courte (PushNotification, < 200 caractères, ce qu'il faut faire en premier), puis écris un résumé en français dans cette conversation avec les commandes proposées. Si tout est à jour, écris juste une ligne « RAS » avec la date, sans notification.
