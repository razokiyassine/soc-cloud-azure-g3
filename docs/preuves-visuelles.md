# Architecture et preuves visuelles

Ces captures du laboratoire sont historiques. Elles illustrent les résultats observés, sans constituer un audit de sécurité de production. Les configurations privées, journaux bruts et captures comportant des secrets ou des identifiants Azure sensibles n'ont pas été publiés. Certaines captures terminal montrent les noms génériques des ressources et le chemin local du projet.

## Architecture V2

![Architecture V2](assets/architecture-v2.png)

[Version vectorielle SVG](assets/architecture-v2.svg).

Les icônes de services sont issues du [catalogue officiel Microsoft Azure Architecture Icons](https://learn.microsoft.com/azure/architecture/icons/). Le diagramme décrit les flux logiques et les contrôles ; les encadrés orange indiquent les fonctions dont la validation est partielle. K3s est installé dans la VM APP, et non dans Azure Kubernetes Service.

## Architecture V1 (version de la démonstration)

![Architecture V1](assets/architecture-v1.png)

L'architecture initiale comprend deux VM Linux, Azure Monitor, Log Analytics, Sentinel, l'application K3s et les playbooks SOAR.

## Validation des détections V1

![Résultats R01 à R15](assets/validation-v1.png)

15 règles sur 15 validées dans les scénarios du laboratoire ; aucune correspondance sur 15 fenêtres normales. Délai moyen de détection : 428,31 secondes. Le résultat n'est pas un taux de faux positifs en production.

## Audit Linux V2

![Collecte Auditd](assets/auditd-v2.png)

La capture montre les deux types d'événements synthétiques (exécution et modification de fichier) collectés dans Syslog. À cet instant, la validation Sentinel était encore en attente ; les incidents R22/R23 ont été observés ultérieurement.

## Foundational CSPM

![Defender for Cloud](assets/defender-v2.png)

11 ressources évaluées et Secure Score de 55 % dans cette vue historique. Les 23 recommandations n'étaient pas encore évaluées par niveau de risque. Ce score n'est ni un taux de conformité global ni la preuve d'une activation du plan Defender CSPM premium.

Pour les autres contrôles et leurs limites, voir [le bilan V2](14-etat-v2.md).
