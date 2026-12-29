# Cahier des charges — SOC Cloud G3

**Établissement :** EMSI, 5e année, groupe G3. **Sujet officiel :** conception d'une plateforme de supervision et de détection des menaces dans le Cloud. **Encadrant :** Pr. Hatim Jaadouni. **Version de travail :** 23/12/2026 ; à relire et valider par le groupe. Référence : énoncé officiel, sections 2 à 6.

## 1. Contexte et problématique

Une infrastructure Cloud combine des ressources réseau, des identités, des VM, des applications conteneurisées, des bases de données et du stockage objet. Chaque composant produit des journaux dont la forme, le niveau et l'emplacement diffèrent. Sans collecte centralisée, une modification IAM, un refus de connexion ou une opération API Kubernetes peut être difficile à relier à d'autres événements. Le projet construit un laboratoire où l'on peut démontrer la chaîne complète de supervision, de détection, d'investigation et de réponse, sans attaquer une infrastructure tierce.

## 2. Objectifs fonctionnels et critères d'acceptation

| ID | Besoin | Critère vérifiable |
|---|---|---|
| CF01 | Déployer un Cloud segmenté et reproductible | Deux sous-réseaux et deux VM, NSG à droits minimaux, Terraform, tests autorisés et refusés. |
| CF02 | Héberger un workload applicatif représentatif | Kubernetes léger, application web, PostgreSQL privé, persistance, tests d'isolation et de privilèges. |
| CF03 | Sécuriser stockage et accès IAM | Blob privé du point de vue des permissions et du pare-feu ; OAuth par identité managée ; accès permis/refusé réellement vérifié. |
| CF04 | Centraliser les sources attendues | Cloud et IAM, système, application, Kubernetes, DB, Blob et flux réseau : événements authentiques identifiables, pas uniquement des données synthétiques. |
| CF05 | Corréler et visualiser | SIEM central, alertes et incidents, inventaire, disponibilité, chronologie et tableaux de bord accessibles. |
| CF06 | Détecter les comportements suspects | Au moins quinze règles et mapping ATT&CK, requêtes et contrôles positifs/négatifs, incidents correspondants ; enrichissement threat intelligence à démontrer. |
| CF07 | Tester et mesurer | Scénarios contrôlés répétables, mesure du taux de détection sur le jeu testé, faux positifs de référence, temps événement-à-alerte, analyse des limites. |
| CF08 | Orchestrer la réponse | Au moins trois playbooks fonctionnels (notification, tâche/ticket, confinement), journaux d'exécution, approbation humaine pour toute restriction réseau et restauration. |
| CF09 | Livrer et transmettre | Architecture documentée, rapport, code/versionnement Git, démonstration reproductible, supports de soutenance et vidéo de secours. |

La matrice `00-enonce-conformite.md` détaille les huit livrables L1-L8 et les contrôles de l'énoncé. La pondération proposée (12,5 points par livrable) n'est pas une note officielle. Aucune exigence du sujet n'est supprimée par le périmètre temporel.

## 3. Périmètre et règles d'engagement

- Abonnement Azure for Students dédié et groupe de ressources `rg-soc-cloud-g3` ; localisation Italy North selon la politique de l'abonnement.
- Deux VM Linux, APP (K3s, application et PostgreSQL) et TEST (générateur de scénarios autorisés). Jeux de données fictifs et comptes temporaires ; pas de collecte de données privées d'autres étudiants.
- Tests uniquement de l'application privée, des ressources du laboratoire et de leurs identités autorisées. Interdiction de tests sur internet public, de collecte de vrais identifiants et d'exfiltration de données tierces.
- Actions administratives via Azure CLI et compte autorisé ; clés d'administration et jetons exclus du code, des captures publiques et du dépôt Git.
- Les modifications de permissions et de réseau sont limitées au labo, approuvées dans un plan ou avant un scénario, documentées et remises à l'état initial lorsqu'elles sont temporaires.

## 4. Contraintes non fonctionnelles

| Contrainte | Exigence et mécanisme |
|---|---|
| Temps | 12 heures maximum pour le premier jour ; viser 70-80 % mesurés sur la matrice complète ; bilan et approbation avant dépassement ou poursuite au-delà de cet objectif. |
| Budget | 100 USD de crédit initial ; enveloppe du premier jour approuvée de 20 USD, non assimilée à un plafond automatique. Estimer les nouveaux services, vérifier Cost Management, désallouer hors usage. |
| Sécurité | Contrôle d'accès par moindre privilège et identité managée, interdiction d'exposer le service web ou DB sur internet, réseau et permissions séparés, secrets non publiés. |
| Traçabilité | Heure UTC dans les scénarios, événements Azure et incidents, preuves de succès et d'échec. Résultats bruts privés. |
| Maintenabilité | Terraform paramétré, manifests Kubernetes, scripts versionnables et procédures de reprise ; plan explicite avant application. |
| Disponibilité | Laboratoire mono-noeud, non HA. Vérifier les sondes et la persistance ; ne pas prétendre une disponibilité de production. |

## 5. Risques et traitement

| Risque | Impact | Traitement / risque résiduel |
|---|---|---|
| Restrictions de région et quotas | Déploiement bloqué | Vérifications CLI, choix Italy North et SKU réellement disponibles ; restrictions restent dépendantes du tenant. |
| Coûts imprévus, ingestion excessive | Crédit épuisé | Estimation des postes, suivi des crédits, cap journalier de collecte, ressources optionnelles désactivées au départ. Le cap peut réduire la visibilité et n'est pas un plafond financier. |
| Exposition ou permission excessive | Accès non autorisé au labo | NSG privés, accès administrateur /32, Blob OAuth scope conteneur, tests de refus, rôles des playbooks étroitement limités. |
| Perte d'accès SSH dynamique | Interruption du travail | Adresse administrateur mise à jour par plan, Azure Run Command authentifié comme solution de continuité. |
| Événement retardé / bruit | Faux résultat d'évaluation | Horodatage par scénario, confirmation de l'ingestion, comparaison avec la baseline, corrélation par source et incident, preuve distincte des écarts. |
| Blocage de l'application lors de la réponse | Interruption du service de test | Approbation humaine, refus temporaire d'un flux spécifique, vérification avant/pendant/après, procédure de restauration. |
| Dépendances/fuite de secrets | Vulnérabilité ou divulgation | Versionner les sources, ignorer état Terraform, secrets et fichiers bruts, relire avant publication ; scan d'image/IaC reste à démontrer. |
| Architectural : recouvrement des CIDR | Risque d'évolution des routes | Bloc pod observé distinct des sous-réseaux utilisés, mais CIDR global superposé ; futur redéploiement avec plage pods dédiée. |

## 6. Organisation du travail et validation

Le cadrage/budget est suivi dans `05-planning-avancement.md` et `12-gestion-budget.md`. Le socle réseau, applicatif et IAM est prioritaire, puis collecte et règles, tests et mesure, réponse, documentation. La revue des preuves détermine l'avancement, et non le nombre de lignes de code. À l'heure de cette version : réseau, Kubernetes, Blob, sources principales, Workbook et 15 règles validés ; collecte des flux, enrichissement threat intelligence et automatisations encore à terminer, dépôt GitHub à créer, livrables de soutenance à finaliser. La revue de l'encadrant et les réunions périodiques prévues au sujet restent à organiser.
