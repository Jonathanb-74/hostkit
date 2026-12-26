# Recevoir les alertes par mail

hostkit contrôle le serveur toutes les 10 minutes et t'écrit quand quelque chose ne va pas : site en
erreur, tâche de fond arrêtée, sauvegarde ou copie en échec, disque presque plein, redémarrage à prévoir...
Ce sont les mêmes points que sur la page d'état, qui n'a pas besoin d'être installée.

## Configurer

Il te faut une adresse d'envoi et les réglages SMTP de ton fournisseur de mail. Lance la commande
toi-même en SSH : hostkit demande le mot de passe sans l'afficher.

```bash
hostkit alertes configurer --serveur smtp.example.com --utilisateur serveur@example.com --a moi@example.com
hostkit alertes tester
```

`tester` envoie un message d'essai, puis active la surveillance.

| Option | Rôle |
|---|---|
| `--a` | une ou plusieurs adresses, séparées par des virgules |
| `--de` | adresse d'expédition, si elle est différente de l'utilisateur |
| `--port` | 587 par défaut ; 465 est aussi courant |
| `--chiffrement` | déduit du port ; `aucun` seulement pour un relais local sans mot de passe |

- Utilise une adresse réservée aux serveurs plutôt que ta boîte personnelle.
- Certains fournisseurs demandent un « mot de passe d'application », ou bloquent l'envoi SMTP par défaut :
  regarde leur aide si l'identification est refusée.

## Quand un message part

- **Nouveau problème** : après deux contrôles de suite, donc 10 à 20 minutes. Une mise à jour en cours
  n'alerte pas.
- **Rappel** : une fois par jour tant que rien n'est réglé, sauf pour un simple redémarrage à prévoir.
- **Problème réglé** : un message le confirme.

Si l'envoi échoue, il est retenté au contrôle suivant.

## Ce que ces alertes ne voient pas

Un serveur éteint ou coupé d'internet ne peut pas t'écrire. Pour ce cas, ajoute une surveillance
extérieure : un service qui visite tes sites, ou un outil installé sur une autre machine.

## Voir, changer, arrêter

```bash
hostkit alertes              # montre les réglages, sans le mot de passe
hostkit alertes configurer   # remplace les réglages
hostkit alertes desactiver   # arrête les alertes et efface les réglages
```
