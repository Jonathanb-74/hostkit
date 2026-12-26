<?php

// Page d'état du serveur : lit etat.json et l'affiche. Aucune action possible.

declare(strict_types=1);
require __DIR__.'/fonctions.php';

header("Content-Security-Policy: default-src 'none'; style-src 'self'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'");
header('X-Content-Type-Options: nosniff');
header('X-Robots-Tag: noindex, nofollow');
header('Referrer-Policy: no-referrer');
header('Cache-Control: no-store');

$fichier = getenv('HOSTKIT_ETAT') ?: '/var/lib/hostkit/etat.json'; // la variable ne sert qu'aux tests
$etat = is_readable($fichier) ? json_decode((string) file_get_contents($fichier), true) : null;
$maintenant = time();

if (is_array($etat)) {
    if (in_array($etat['fuseau'], timezone_identifiers_list(DateTimeZone::ALL_WITH_BC), true)) {
        date_default_timezone_set($etat['fuseau']);
    }
    $alertes = alertes($etat, $maintenant);
    $prod = $etat['profil'] === 'prod';
    $enAlerte = array_column($alertes, 0);
    $projets = array_filter($etat['projets'], fn ($p) => $p['type'] !== 'gestion');
    $sauvegardes = array_filter(array_column($projets, 'sauvegardes', 'nom'));
    $nb = count($alertes);
    $sansCopie = array_column(array_filter($projets, fn ($p) => ! $p['envois'] && ($p['base'] !== null || $p['fichiers_declares'])), 'nom');
}
?>
<!DOCTYPE html>
<html lang="fr">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<meta http-equiv="refresh" content="300">
<title><?= is_array($etat) ? e($etat['serveur']) : 'Serveur' ?> – état</title>
<link rel="stylesheet" href="style.css">
</head>
<body>
<?php if (! is_array($etat)) { ?>
<header><h1>Pas encore d'informations</h1><p>La première collecte n'a pas eu lieu, ou elle a échoué.</p></header>
<?php } else { ?>
<header>
  <p class="serveur"><?= e($etat['serveur']) ?> · <?= $prod ? 'production' : 'développement' ?></p>
  <h1><?= $nb === 0 ? 'Tout va bien' : ($nb === 1 ? '1 point à vérifier' : "$nb points à vérifier") ?></h1>
  <?php if ($alertes) { ?>
  <ul class="alertes">
    <?php foreach ($alertes as [$nom, $message]) { ?>
    <li><?php if ($nom !== null) { ?><strong><?= e($nom) ?></strong> <?php } ?><?= e($message) ?></li>
    <?php } ?>
  </ul>
  <?php } ?>
  <dl class="chiffres">
    <div><dt>Disque libre</dt><dd><?= e(taille($etat['disque']['libre'])) ?></dd><dd class="note">sur <?= e(taille($etat['disque']['total'])) ?></dd></div>
    <div><dt>Mémoire libre</dt><dd><?= e(taille($etat['memoire']['libre'])) ?></dd><dd class="note">sur <?= e(taille($etat['memoire']['total'])) ?></dd></div>
    <div><dt>Mises à jour</dt><dd><?= $etat['paquets'] === null ? '?' : e($etat['paquets']) ?></dd><dd class="note"><?= $etat['redemarrer'] ? 'redémarrage nécessaire' : 'paquets en attente' ?></dd></div>
    <div><dt>Démarré</dt><dd><?= e(ilya($etat['demarrage'], $maintenant)) ?></dd><dd class="note"><?= e($etat['systeme']) ?></dd></div>
  </dl>
</header>

<main>
  <h2>Projets</h2>
  <?php if (! $projets) { ?><p>Aucun projet pour l'instant.</p><?php } else { ?>
  <table>
    <thead><tr><th>Projet</th><th>Accès</th><th>Version</th><th>Tâches de fond</th><th>Dernière sauvegarde</th></tr></thead>
    <tbody>
    <?php foreach ($projets as $p) {
        $probleme = in_array($p['nom'], $enAlerte, true); ?>
    <tr>
      <th scope="row">
        <?= e($p['nom']) ?>
        <span class="etat <?= $probleme ? 'ko' : ($p['local'] === null ? 'neutre' : 'ok') ?>"><?= $probleme ? 'à vérifier' : ($p['local'] === null ? 'pas de site' : 'en service') ?></span>
        <?php if ($p['session'] !== null) { ?><span class="note">Session Claude <?= $p['session'] === 'active' ? 'active' : 'arrêtée' ?></span><?php } ?>
      </th>
      <td data-l="Accès">
        <div class="acces"><span class="note">Cloudflare</span>
          <?php if ($p['public'] === null) { ?><span class="note">non publié</span><?php } else { ?>
          <span><?= lien($p['public'], preg_replace('#^https://#', '', $p['public'])) ?>
            <span class="note"><?= ['protege' => 'avec connexion', 'public' => 'ouvert à tous', 'injoignable' => 'ne répond pas'][$p['acces']] ?? 'accès non vérifié' ?></span></span>
          <?php } ?></div>
        <div class="acces"><span class="note">Local</span>
          <?php if ($p['local'] === null) { ?><span class="note">pas de site</span><?php } else { ?>
          <span><?= lien($p['local'], preg_replace('#^http://#', '', $p['local'])) ?></span>
          <?php } ?></div>
        <?php if ($p['depot'] !== null) { ?>
        <div class="acces"><span class="note">Dépôt</span> <span><?= lien($p['depot'], ltrim((string) parse_url($p['depot'], PHP_URL_PATH), '/')) ?></span></div>
        <?php } ?>
      </td>
      <td data-l="Version">
        <?php if ($p['version'] === null) { ?><span class="note">aucune</span><?php } else { ?>
        <?= e($p['version']['sujet']) ?>
        <span class="note"><?= e($p['version']['commit']) ?>, <?= e(date('d/m/Y', $p['version']['date'])) ?></span>
        <?php } ?>
      </td>
      <td data-l="Tâches de fond">
        <?php foreach (tachesGroupees($p['taches']) as $nom => $t) {
            $ok = $t['marche'] === $t['total'];
            $texte = $ok ? 'en marche' : ($t['marche'] ? "{$t['marche']} sur {$t['total']} en marche" : "à l'arrêt"); ?>
        <div><?= e(nomTache($t['total'] > 1 ? "$nom:{$t['total']}" : $nom)) ?> <span class="etat <?= $ok ? 'ok' : 'ko' ?>"><?= e($texte) ?></span></div>
        <?php } ?>
        <?php foreach ($p['taches_manquantes'] as $t) { ?>
        <div><?= e(nomTache($t)) ?> <span class="etat <?= $prod ? 'ko' : 'neutre' ?>">pas lancé</span></div>
        <?php } ?>
        <?php if (! $p['taches'] && ! $p['taches_manquantes']) { ?><span class="note">aucune</span><?php } ?>
      </td>
      <td data-l="Dernière sauvegarde">
        <?php if ($p['sauvegardes']) { ?>
        <div>Base <?= e(ilya($p['sauvegardes'][0]['date'], $maintenant)) ?>
        <span class="note"><?= e(taille($p['sauvegardes'][0]['taille'])) ?></span></div>
        <?php } elseif ($p['base'] !== null) { ?><div>Base <span class="note">jamais</span></div><?php } ?>
        <?php if ($p['copies']) { ?>
        <div>Fichiers <?= e(ilya($p['copies'][0], $maintenant)) ?></div>
        <?php } elseif ($p['fichiers_declares']) { ?><div>Fichiers <span class="note">jamais</span></div><?php } ?>
        <?php if ($p['base'] === null && ! $p['fichiers_declares'] && ! $p['sauvegardes'] && ! $p['copies']) { ?><span class="note">rien de déclaré</span><?php } ?>
        <?php foreach ($p['envois'] as $destination => $envoi) { ?>
        <div>Copie <?= e($destination) ?> <?= $envoi === null ? '<span class="note">jamais</span>' : e(ilya($envoi, $maintenant)) ?></div>
        <?php } ?>
        <?php if ($p['donnees_oubliees']) { ?><span class="note">Non déclaré : <?= e(implode(', ', $p['donnees_oubliees'])) ?></span><?php } ?>
      </td>
    </tr>
    <?php } ?>
    </tbody>
  </table>
  <?php } ?>

  <h2>Sauvegardes des bases</h2>
  <p class="intro"><?= $prod
      ? 'Les bases et les fichiers déclarés sont sauvegardés la nuit et avant chaque mise à jour, puis gardés '.e($etat['sauvegarde_jours']).' jours.'
      : 'Sur un serveur de développement, les données sont sauvegardées sur demande, et la nuit pour les projets copiés ailleurs.' ?>
    <?= $sansCopie ? 'Sans copie hors de ce serveur : '.e(implode(', ', $sansCopie)).'.' : '' ?></p>
  <?php
  $listes = [[$sauvegardes, ''], [$etat['anciennes_sauvegardes'], ' (projet retiré)']];
  if (! $sauvegardes && ! $etat['anciennes_sauvegardes']) { ?><p>Aucune sauvegarde faite par hostkit.</p><?php }
  foreach ($listes as [$liste, $suffixe]) {
      foreach ($liste as $nom => $fichiers) { ?>
  <details>
    <summary><strong><?= e($nom).e($suffixe) ?></strong>
      <span><?= count($fichiers) ?> <?= count($fichiers) > 1 ? 'sauvegardes' : 'sauvegarde' ?>, <?= e(taille(array_sum(array_column($fichiers, 'taille')))) ?> au total</span></summary>
    <ul>
      <?php foreach (array_slice($fichiers, 0, 30) as $f) { ?>
      <li><span><?= e(date('d/m/Y H:i', $f['date'])) ?></span> <span><?= e(taille($f['taille'])) ?></span></li>
      <?php } ?>
    </ul>
    <?php if (count($fichiers) > 30) { ?><p class="note">Les 30 plus récentes sont affichées.</p><?php } ?>
  </details>
  <?php }
      } ?>
</main>
<footer>Informations relevées <?= e(ilya($etat['date'], $maintenant)) ?>, toutes les 5 minutes. Cette page ne peut rien modifier.</footer>
<?php } ?>
</body>
</html>
