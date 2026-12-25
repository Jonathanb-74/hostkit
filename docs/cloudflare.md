# Configurer Cloudflare

À faire une seule fois, pour pouvoir publier tes projets avec `hostkit tunnel`.
Ton domaine doit déjà être géré par Cloudflare.

Les noms des menus peuvent changer légèrement dans le tableau de bord Cloudflare.

## 1. Choisir qui peut ouvrir tes projets

Dans Cloudflare **Zero Trust**, ouvre **Access > Policies** et crée une règle réutilisable :

- **Nom** : `dev-acces` (ou un autre nom, à indiquer ensuite à hostkit)
- **Action** : Allow
- **Include** : Emails, puis les adresses des personnes autorisées

## 2. Créer un jeton

Dans ton profil Cloudflare, ouvre **API Tokens** et crée un jeton personnalisé avec ces droits :

| Type | Droit | Niveau |
|---|---|---|
| Account | Cloudflare Tunnel | Edit |
| Account | Access: Apps and Policies | Edit |
| Zone | Zone | Read |
| Zone | DNS | Edit |

Limite-le à ton compte et à ton domaine, puis copie le jeton : il n'est affiché qu'une fois.

## 3. Le donner à hostkit

**Pendant l'installation** : indique ton domaine, puis colle le jeton quand il est demandé.
Rien ne s'affiche pendant la saisie, c'est normal.

**Après l'installation** : renseigne ton domaine dans `/etc/hostkit/hostkit.conf` (ligne `CF_ZONE`),
puis relance `sudo ./install.sh`. Le jeton sera demandé.

**Si tu as plusieurs serveurs** : donne à chacun un nom de tunnel (`CF_TUNNEL_NAME`) et un suffixe
(`CF_SUFFIX`) différents. Sinon, ils se partageraient les visites.

## 4. Publier

```bash
hostkit tunnel blog
```

L'adresse s'affiche à la fin, par exemple `https://blog-dev.example.net`. Elle peut mettre une ou
deux minutes à fonctionner.

Les journaux d'accès Apache montrent l'adresse réelle des visiteurs. S'ils n'affichent que `127.0.0.1`,
le site date d'une ancienne version de hostkit : mets hostkit à jour, puis lance `hostkit web blog`.
