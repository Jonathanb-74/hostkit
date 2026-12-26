<?php

// Fonctions d'affichage de la page d'état. Aucune ne modifie quoi que ce soit.

function e(mixed $v): string
{
    return htmlspecialchars((string) $v, ENT_QUOTES | ENT_SUBSTITUTE, 'UTF-8');
}

function taille(int|float $octets): string
{
    foreach (['o', 'Ko', 'Mo', 'Go'] as $unite) {
        if ($octets < 1000) {
            return ($octets < 10 && $unite !== 'o' ? number_format($octets, 1, ',') : round($octets)).' '.$unite;
        }
        $octets /= 1000;
    }

    return number_format($octets, 1, ',').' To';
}

function ilya(int $date, int $maintenant): string
{
    $s = max(0, $maintenant - $date);

    return match (true) {
        $s < 60 => "à l'instant",
        $s < 3600 => 'il y a '.intdiv($s, 60).' min',
        $s < 172800 => 'il y a '.intdiv($s, 3600).' h',
        default => 'il y a '.intdiv($s, 86400).' jours',
    };
}

/** Lien, seulement vers une adresse web : le reste est affiché comme du texte. */
function lien(?string $url, string $texte): string
{
    if (! preg_match('#^https?://#', (string) $url)) {
        return e($texte);
    }

    return '<a href="'.e($url).'" target="_blank" rel="noopener noreferrer">'.e($texte).'</a>';
}

function repond(?string $code): bool
{
    return (bool) preg_match('/^(2..|3..|401|403)$/', (string) $code);
}

function nomTache(string $t): string
{
    if (preg_match('/^worker:(\d+)$/', $t, $m)) {
        return $m[1] === '1' ? 'Worker' : $m[1].' workers';
    }

    return ['scheduler' => 'Planificateur', 'worker' => 'Worker', 'reverb' => 'Reverb', 'demon' => 'Démon'][$t] ?? $t;
}

/** Tâches regroupées par nom : [nom => ['total' => n, 'marche' => n]]. Un projet peut avoir plusieurs workers. */
function tachesGroupees(array $taches): array
{
    $g = [];
    foreach ($taches as $t) {
        $g[$t['nom']] ??= ['total' => 0, 'marche' => 0];
        $g[$t['nom']]['total']++;
        $g[$t['nom']]['marche'] += in_array($t['etat'], ['RUNNING', 'STARTING'], true) ? 1 : 0;
    }

    return $g;
}

/** Points à vérifier : liste de [projet ou null, message]. */
function alertes(array $etat, int $maintenant): array
{
    $a = [];
    $prod = $etat['profil'] === 'prod';

    if ($maintenant - $etat['date'] > 12 * 60) {
        $a[] = [null, 'Ces informations ne sont plus à jour : la dernière collecte date d\''.ilya($etat['date'], $maintenant)];
    }
    if ($etat['redemarrer']) {
        $a[] = [null, 'Le serveur doit redémarrer pour terminer ses mises à jour'];
    }
    if ($etat['disque']['libre'] < 0.15 * $etat['disque']['total']) {
        $a[] = [null, 'Disque presque plein : il reste '.taille($etat['disque']['libre'])];
    }
    foreach ($etat['pannes'] as $service) {
        $a[] = [null, $service === 'hostkit-sauvegarde.service'
            ? 'La dernière sauvegarde automatique a échoué'
            : "Service en échec : $service"];
    }

    foreach ($etat['projets'] as $p) {
        if ($p['local'] !== null && ! repond($p['code'])) {
            $a[] = [$p['nom'], match ($p['code']) {
                '503' => 'Le site est en maintenance ou indisponible (503)',
                '000', null => 'Le site ne répond pas',
                default => "Le site renvoie une erreur ({$p['code']})",
            }];
        }
        if (! $prod && $p['acces'] === 'public') {
            $a[] = [$p['nom'], 'Ce projet de développement est en ligne sans page de connexion'];
        }
        if ($p['acces'] === 'injoignable') {
            $a[] = [$p['nom'], "L'adresse publique ne répond pas"];
        }
        if ($p['session'] === 'failed') {
            $a[] = [$p['nom'], 'La session Claude est en échec'];
        }
        foreach (tachesGroupees($p['taches']) as $nom => $t) {
            $arret = $t['total'] - $t['marche'];
            if ($arret > 0) {
                $a[] = [$p['nom'], nomTache($nom).($t['total'] > 1 ? " : $arret sur {$t['total']}" : '')." à l'arrêt"];
            }
        }
        if ($prod && $p['taches_manquantes']) {
            $a[] = [$p['nom'], 'À lancer, semble nécessaire : '.implode(', ', array_map('nomTache', $p['taches_manquantes']))];
        }
        if ($prod && $p['donnees_oubliees']) {
            $a[] = [$p['nom'], 'Données peut-être jamais sauvegardées : '.implode(', ', array_slice($p['donnees_oubliees'], 0, 5))
                .(count($p['donnees_oubliees']) > 5 ? '…' : '')];
        }
        if ($prod && $p['fichiers_declares']) {
            $copie = $p['copies'][0] ?? null;
            if ($copie === null) {
                $a[] = [$p['nom'], "Les fichiers n'ont jamais été sauvegardés"];
            } elseif ($maintenant - $copie > 26 * 3600) {
                $a[] = [$p['nom'], 'Dernière sauvegarde des fichiers '.ilya($copie, $maintenant)];
            }
        }
        // 26 h : la sauvegarde de la nuit ne part pas toujours à la même minute
        if ($prod && $p['base'] !== null) {
            $derniere = $p['sauvegardes'][0]['date'] ?? null;
            if ($derniere === null) {
                $a[] = [$p['nom'], 'La base n\'a jamais été sauvegardée'];
            } elseif ($maintenant - $derniere > 26 * 3600) {
                $a[] = [$p['nom'], 'Dernière sauvegarde '.ilya($derniere, $maintenant)];
            }
        }
        foreach ($p['envois'] as $destination => $envoi) {
            if ($envoi === null) {
                $a[] = [$p['nom'], "Jamais copié vers « $destination »"];
            } elseif ($maintenant - $envoi > 26 * 3600) {
                $a[] = [$p['nom'], "Dernière copie vers « $destination » ".ilya($envoi, $maintenant)];
            }
        }
    }

    return $a;
}
