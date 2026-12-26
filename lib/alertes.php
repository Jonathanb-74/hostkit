<?php

// Décide s'il faut écrire, et rédige le message. L'envoi est fait par lib/alertes.sh.
//
//   php alertes.php verifier <etat.json> <memoire.json> <nouvelle memoire> <de> <a> <lien>
//   php alertes.php essai <serveur> <de> <a> <lien>
//
// Un message complet sort sur la sortie standard ; rien s'il n'y a rien à dire.
// Un problème doit être vu deux fois de suite : une mise à jour en cours n'alerte pas.

declare(strict_types=1);
require dirname(__DIR__).'/page/fonctions.php';

const RAPPEL = 86400;

/** Le même problème garde la même clé, même si sa durée ou l'espace restant change. */
function cle(?string $nom, string $message): string
{
    return ($nom ?? '').'|'.trim((string) preg_replace("/(d'il y a|il y a|d'à l'instant|à l'instant|: il reste).*$/u", '', $message));
}

function phrase(?string $nom, string $message): string
{
    // Un nom de fichier du projet peut contenir n'importe quoi
    return '- '.($nom !== null ? "$nom : " : '').preg_replace('/[\x00-\x1F\x7F]/', '?', $message);
}

/** @param array<string, list<string>> $parties */
function message(string $serveur, string $sujet, array $parties, string $de, string $a, string $lien): string
{
    $corps = '';
    foreach ($parties as $titre => $lignes) {
        if ($lignes) {
            $corps .= ($titre !== '' ? "$titre\n" : '').implode("\n", $lignes)."\n\n";
        }
    }
    $corps .= ($lien !== '' ? "Page d'état : $lien\n" : '')."Message automatique de hostkit, serveur $serveur.\n";
    $entetes = [
        'Date: '.date(DATE_RFC2822),
        "From: hostkit $serveur <$de>",
        'To: '.str_replace(',', ', ', $a),
        'Subject: =?UTF-8?B?'.base64_encode("[$serveur] $sujet").'?=',
        'Message-ID: <'.bin2hex(random_bytes(12)).'@'.substr((string) strrchr($de, '@'), 1).'>',
        'Auto-Submitted: auto-generated',
        'MIME-Version: 1.0',
        'Content-Type: text/plain; charset=UTF-8',
        'Content-Transfer-Encoding: quoted-printable',
    ];

    return implode("\r\n", $entetes)."\r\n\r\n".quoted_printable_encode(str_replace("\n", "\r\n", $corps));
}

/** Compare les problèmes du moment à ceux déjà connus : [mémoire, sujet ou null, parties]. */
function comparer(array $alertes, array $memoire, int $maintenant): array
{
    $actuels = $nouveaux = $suite = $regles = [];
    foreach ($alertes as [$nom, $texte]) {
        $actuels[cle($nom, $texte)] = phrase($nom, $texte);
    }

    $dernier = $memoire['dernier'] ?? 0;
    $suivante = [];
    foreach ($actuels as $cle => $phrase) {
        $connu = $memoire['problemes'][$cle] ?? null;
        if ($connu !== null && ! $connu['signale']) {
            $nouveaux[] = $phrase;
        } elseif ($connu !== null) {
            $suite[$cle] = $phrase;
        }
        $suivante[$cle] = ['phrase' => $phrase, 'signale' => $connu !== null];
    }
    foreach ($memoire['problemes'] ?? [] as $cle => $connu) {
        if ($connu['signale'] && ! isset($actuels[$cle])) {
            $regles[] = $connu['phrase'];
        }
    }

    // Un redémarrage à prévoir ne mérite pas un message chaque jour
    $aRappeler = array_filter(array_keys($suite), fn ($c) => ! str_contains($c, 'doit redémarrer'));
    $nb = count($nouveaux);
    $sujet = match (true) {
        $nb === 1 => '1 nouveau problème',
        $nb > 1 => "$nb nouveaux problèmes",
        $regles && ! $suite => "Tout est rentré dans l'ordre",
        (bool) $regles => count($regles) === 1 ? '1 problème réglé' : count($regles).' problèmes réglés',
        $aRappeler && $maintenant - $dernier >= RAPPEL => 'Rappel : '.(count($suite) === 1 ? '1 problème en cours' : count($suite).' problèmes en cours'),
        default => null,
    };

    return [
        ['dernier' => $sujet === null ? $dernier : $maintenant, 'problemes' => $suivante],
        $sujet,
        ['Nouveau :' => $nouveaux, 'Toujours en cours :' => array_values($suite), 'Réglé :' => $regles],
    ];
}

$mode = $argv[1] ?? '';
if ($mode === 'essai') {
    [, , $serveur, $de, $a, $lien] = $argv;
    echo message($serveur, "Essai des alertes : c'est bon", ['' => ['Les alertes de ce serveur arriveront à cette adresse.']], $de, $a, $lien);
} elseif ($mode === 'verifier') {
    [, , $fichierEtat, $fichierMemoire, $fichierSuivant, $de, $a, $lien] = $argv;
    $etat = json_decode((string) file_get_contents($fichierEtat), true);
    if (! is_array($etat)) {
        fwrite(STDERR, "état du serveur illisible\n");
        exit(1);
    }
    if (in_array($etat['fuseau'], timezone_identifiers_list(DateTimeZone::ALL_WITH_BC), true)) {
        date_default_timezone_set($etat['fuseau']);
    }
    // Un envoi qui a échoué ne doit pas être annoncé au suivant
    $etat['pannes'] = array_values(array_diff($etat['pannes'], ['hostkit-alertes.service']));
    $memoire = is_file($fichierMemoire) ? json_decode((string) file_get_contents($fichierMemoire), true) : null;
    [$suivante, $sujet, $parties] = comparer(alertes($etat, time()), is_array($memoire) ? $memoire : [], time());
    file_put_contents($fichierSuivant, json_encode($suivante, JSON_UNESCAPED_UNICODE | JSON_INVALID_UTF8_SUBSTITUTE | JSON_THROW_ON_ERROR));
    if ($sujet !== null) {
        echo message($etat['serveur'], $sujet, $parties, $de, $a, $lien);
    }
} else {
    fwrite(STDERR, "usage : alertes.php verifier|essai ...\n");
    exit(1);
}
