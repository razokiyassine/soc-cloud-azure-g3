# SOC Cloud Azure — Groupe 3

Projet académique de sécurité Cloud (EMSI Rabat, 2026–2027). Étudiants : Yassine Razoki et Walid Rhazouani. Encadrant : Pr. Hatim Jaadouni.

## Objectif

Concevoir un SOC Cloud natif sur Microsoft Azure, capable de centraliser les journaux, détecter des événements suspects, créer des incidents et assister la réponse. Le laboratoire utilise uniquement des ressources autorisées et des scénarios contrôlés. Il ne s'agit pas d'une infrastructure de production.

## Architecture

![Architecture V2 du SOC Cloud Azure](docs/assets/architecture-v2.png)

*Schéma de l'architecture V2 avec les icônes officielles Microsoft Azure. Les encadrés orange signalent les validations partielles ou en attente.*

[Architecture historique V1](docs/assets/architecture-v1.png) • [Preuves visuelles et légendes](docs/preuves-visuelles.md)


Les flèches représentent l'architecture ; elles ne signifient pas que chaque source V2 a été validée de bout en bout. Voir [état V2](docs/14-etat-v2.md).

## Résultats et évolution

| Fonction | V1 livrée (23 décembre 2026) | V2 — dernier relevé du 26 décembre 2026 |
|---|---|---|
| Infrastructure | 2 VM Ubuntu, 2 sous-réseaux, K3s, Web, PostgreSQL, Blob | 3 VM (Windows ajouté), 3 sous-réseaux, architecture V1 conservée |
| Détection | 15/15 règles liées à des incidents | 21 règles déployées, 5/6 nouvelles règles avec incidents observés ; R27 préparée uniquement |
| Prévention | NSG, NetworkPolicy, RBAC, identités managées | ABAC testé, Key Vault et rotation testés, trois policies Audit conformes, Foundational CSPM |
| Télémétrie | Syslog, Heartbeat, AzureActivity, logs applicatifs/Kubernetes/DB et Blob | Auditd et Windows/Sysmon validés ; Flow Logs stockés ; diagnostics supplémentaires partiellement validés |
| SOAR | Notification, création de tâche, confinement avec restauration | 3 playbooks conservés ; notification et tâche testées sur incident Windows ; diagnostics configurés |
| Évaluation | 16 alertes/16 incidents ; délai moyen 428,31 s ; 0 correspondance sur 15 fenêtres normales | Latence V2 non recalculée ; aucune extrapolation à la production |

Le score de conformité V1 de 71,43 % était une estimation selon la matrice interne, pas une note officielle. Le score global V2 n'est pas calculé. Le Secure Score Defender observé (54–55 %) est un indicateur différent.

## Documentation et livrables

- [Cahier des charges](docs/01-cahier-des-charges.md) et [état de l'art](docs/02-etat-de-l-art.md)
- [Architecture V1 réalisée](docs/03b-architecture-realisee.md) et [architecture cible](docs/03-architecture.md)
- [Guide de déploiement et de reproduction](docs/deploiement.md)
- [Résultats expérimentaux V1](results/detection-summary.md) et [état V2](docs/14-etat-v2.md)
- [Catalogue des règles](detections/catalog.json), [SOAR](soar/README.md) et [Workbook](dashboard/README.md)
- [Démonstration V1](docs/demonstration.md) et [preuves visuelles](docs/preuves-visuelles.md)
- [Sécurité de publication](SECURITY.md)

## Organisation du code

| Dossier | Contenu |
|---|---|
| `infrastructure/terraform/` | Infrastructure as Code AzureRM |
| `infrastructure/arm/` | Templates Bastion et Flow Logs |
| `app/` | Application Python, Dockerfile et tests |
| `kubernetes/` | Manifests K3s, PostgreSQL, politiques réseau |
| `detections/` | 22 définitions KQL (21 déployées au dernier relevé, 1 préparée) |
| `dashboard/` | Requêtes du Workbook |
| `soar/` | Templates des workflows Logic Apps |
| `scripts/` | Scripts PowerShell, Bash et Python : préparation, installation, validation |
| `docs/`, `results/` | Documentation et résultats agrégés |

Les scripts d'origine contiennent des conventions de nommage propres à ce laboratoire. La copie publique remplace le suffixe Azure réel par `00000000` ; voir le guide pour l'adaptation locale. Ne jamais appliquer un plan sur un abonnement tiers ou déployer sans valider le budget et les droits. Les identifiants, états, plans et configurations privées ne sont pas inclus.
