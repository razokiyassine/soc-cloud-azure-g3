# Résultats expérimentaux — SOC Cloud G3

Campagne contrôlée du 23 décembre 2026. Les scénarios ont uniquement ciblé les ressources autorisées du laboratoire Azure. Le catalogue de 15 règles est dans `detections/catalog.json`. Les données détaillées et identifiants sont conservés localement dans `results/raw/` (hors Git).

| Indicateur | Résultat observé | Dénominateur / limite |
|---|---:|---|
| Scénarios positifs exécutés | 6/6 | Six groupes couvrant quinze règles |
| Scénarios normaux exécutés | 3/3 | Trois groupes de trafic/activité autorisés |
| Règles déployées | 15/15 | R01 à R15 |
| Règles détectées et reliées à des incidents | 15/15 (100 %) | Une campagne contrôlée, non généralisable |
| Fenêtres de référence avec match | 0/15 (0 %) | Quinze évaluations sur trois scénarios normaux ; pas un taux de faux positifs en production |
| Alertes / incidents observés | 16 / 16 | R11 a deux alertes et deux incidents ; quinze identifiants de règle distincts |
| Délai moyen événement → alerte | 428,31 s (7 min 08 s) | Moyenne par règle, première alerte associée |
| Délai minimum | 304,2 s | R11 |
| Délai maximum | 603,5 s | R10 |

| Règle | Observations positives KQL* | Correspondances baseline | Incidents associés | Délai (s) | Résultat |
|---|---:|---:|---:|---:|---|
| R01 | 1 | 0 | 1 | 384,9 | PASS |
| R02 | 1 | 0 | 1 | 409,4 | PASS |
| R03 | 1 | 0 | 1 | 380,5 | PASS |
| R04 | 1 | 0 | 1 | 386,7 | PASS |
| R05 | 1 | 0 | 1 | 344,8 | PASS |
| R06 | 1 | 0 | 1 | 319,9 | PASS |
| R07 | 1 | 0 | 1 | 311,7 | PASS |
| R08 | 1 | 0 | 1 | 578,8 | PASS |
| R09 | 1 | 0 | 1 | 571,2 | PASS |
| R10 | 1 | 0 | 1 | 603,5 | PASS |
| R11 | 1 | 0 | 2 | 304,2 | PASS |
| R12 | 1 | 0 | 1 | 464,3 | PASS |
| R13 | 1* | 0 | 1 | 441,2 | PASS (corrélation supplémentaire) |
| R14 | 2 | 0 | 1 | 460,2 | PASS |
| R15 | 1 | 0 | 1 | 463,3 | PASS |

\* Sauf R13, il s'agit du nombre de lignes renvoyées par la requête dans sa fenêtre de test. R13 a initialement renvoyé zéro dans la fenêtre originale. L'événement Azure Activity WRITE Success de la règle NSG jetable a été généré 3,009 secondes après la fin horodatée du script. Son horodatage correspond **exactement** à `StartTime` et `EndTime` de l'alerte R13, dont l'identifiant est relié à l'incident #12. La séquence Start/Accept/Success du WRITE partage un identifiant de corrélation ; DELETE Success concerne la même règle temporaire. Le test est donc validé par cette preuve supplémentaire, sans modifier l'ancienne évaluation ni affirmer qu'elle contenait un match. Le script `finalize-detection-evidence.ps1` reproduit ces vérifications et écrit un CSV final séparé.

## Interprétation et limites

- Le délai de détection inclut l'ingestion, la planification des règles à cinq minutes et la création de l'alerte. Il n'est pas la durée de résolution de l'incident (MTTR).
- L'absence d'alerte sur les fenêtres de référence ne démontre pas un taux de faux positifs nul dans un environnement de production. Les scénarios normaux constituent un échantillon limité, et plusieurs règles partagent une même fenêtre.
- Aucun des quinze cas contrôlés n'a finalement été classé non détecté. R13 illustre la difficulté de corréler les horodatages du client et du fournisseur, et R11 montre des événements/alertes répétés. Les incidents restent à qualifier ; une alerte n'est pas une compromission confirmée.
- Les règles couvrent uniquement les techniques, sources et seuils du catalogue. Aucune prétention de couverture exhaustive de MITRE ATT&CK, de tous les événements Azure ou de validation sur des attaques réelles externes.

## Preuves et reproduction

Captures C021 (scénarios exécutés), C022 (alertes et incidents), C023 (évaluation initiale), C025 (évaluation finale si enregistrée). Exécuter à la racine `scripts/validation/evaluate-detection-scenarios.ps1`, puis `scripts/validation/inspect-r13-correlation.ps1` et, lorsque les exports d'incidents et de preuves sont disponibles, `scripts/validation/finalize-detection-evidence.ps1`. Ne pas mélanger les exports de campagnes distinctes.
