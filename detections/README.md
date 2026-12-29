# SOC-G3 â€“ catalogue de dÃ©tection

Quinze rÃ¨gles planifiÃ©es, des sources Linux, applicatives, Kubernetes, Azure et Blob, et une matrice de tests. Le catalogue JSON contient la sÃ©vÃ©ritÃ©, les techniques MITRE et les tests prÃ©vus ; les seuils sont dans les requÃªtes. Les requÃªtes sont indÃ©pendantes ; leur prÃ©sence dans Git ne dÃ©montre pas leur dÃ©tection effective.

1. ExÃ©cuter `scripts/validation/check-detection-queries.ps1` sur les tables existantes.
2. Approuver les seuls IDs dont la requÃªte retourne `OK`, puis les conserver avec `scripts/setup/set-approved-options.ps1 -DetectionIds ...`.
3. Relire un nouveau plan Terraform, notamment les destructions et changements de ressources non liÃ©s, avant application.
4. ExÃ©cuter les scÃ©narios normaux puis les scÃ©narios contrÃ´lÃ©s sur les seuls systÃ¨mes du laboratoire. Garder des fenÃªtres distinctes, horodatÃ©es en UTC, et vÃ©rifier l'ingestion avant d'interprÃ©ter l'absence d'alerte.
5. Consigner les incidents rÃ©els (`SecurityAlert`, `SecurityIncident`), les Ã©vÃ©nements source, la latence et les rÃ©sultats nÃ©gatifs. Ne pas compter une absence de log comme un vrai nÃ©gatif.

Les scripts `scenario-app.sh`, `scenario-kubernetes.sh`, `scenario-ssh.sh` et `scenario-local-account.sh` simulent des Ã©vÃ©nements bornÃ©s ; ils n'exploitent aucun systÃ¨me externe. Les requÃªtes R12-R15 nÃ©cessitent des opÃ©rations Azure/Blob autorisÃ©es. Les scÃ©narios supprimant des objets ne concernent que les objets jetables qu'ils ont crÃ©Ã©s.

Les Ã©vÃ©nements de gestion, de lecture de Secret, de crÃ©ation de pod ou de suppression Blob peuvent Ãªtre lÃ©gitimes : une alerte exige une investigation, elle n'est pas une preuve de compromission. R13 emploie le mapping Sentinel historique T1562.007, dont la technique actuelle MITRE est T1686.001. Les 15 rÃ¨gles ont une fenÃªtre de 15 min, une frÃ©quence de 5 min, un seuil de rÃ©sultat >0 (les seuils d'Ã©vÃ©nements sont dans KQL) et une suppression de 15 min pour limiter les doublons. La suppression peut masquer un nouveau cas dans sa fenÃªtre et doit Ãªtre levÃ©e ou attendue pour un nouveau test indÃ©pendant.

CompatibilitÃ© constatÃ©e lors du dÃ©ploiement rÃ©el : l'API utilisÃ©e par AzureRM refuse les identifiants de sous-techniques (`T####.###`) dans le champ `techniques`. Le module Terraform transmet donc le parent `T####` ; le mapping dÃ©taillÃ© reste dans la description des rÃ¨gles et `catalog.json`. Pour R13, le parent historique T1562 est utilisÃ© dans Sentinel, et T1686.001 reste indiquÃ© en documentation actuelle. Ce choix ne modifie ni les requÃªtes KQL, ni les seuils, ni la logique de dÃ©tection.

RÃ©fÃ©rences : [Microsoft Sentinel scheduled rules](https://learn.microsoft.com/azure/sentinel/scheduled-rules-overview), [MITRE ATT&CK](https://attack.mitre.org/), [Cloud Firewall T1686.001](https://attack.mitre.org/techniques/T1686/001/), [AzureActivity](https://learn.microsoft.com/azure/azure-monitor/reference/tables/azureactivity), [StorageBlobLogs](https://learn.microsoft.com/azure/azure-monitor/reference/tables/storagebloblogs).

## Extension V2

Six règles supplémentaires R16/R17/R22/R23/R25/R26 ont été déployées. R27 est préparée uniquement. Voir [état V2](../docs/14-etat-v2.md). Les paramètres et résultats du paragraphe V1 ne sont pas automatiquement applicables à R27.
