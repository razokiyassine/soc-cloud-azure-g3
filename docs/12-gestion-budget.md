# Prévision budgétaire — à approuver

## Contraintes

Crédit confirmé dans `captures/C001-azure-student-credit.png` : 100 USD disponibles sur 100, expiration le 23 janvier 2027, dépenses de décembre 0,00 USD au moment de la capture. Aucun coût Azure n'a été engagé par l'assistant. Les quotas, les restrictions et les tarifs effectifs restent à confirmer.

Proposition : enveloppe maximale de 20–30 USD pour la première phase, incluant les marges et la durée de conservation. Aucune ressource facturable ne sera déployée avant confirmation du crédit, des prix régionaux, des quotas et approbation explicite.

## Inventaire et hypothèses du calcul

Région initialement candidate : West Europe. **B2ms et B2s sont indisponibles pour cet abonnement dans West Europe d'après le préflight réel.** Une nouvelle région et/ou une nouvelle taille seront sélectionnées après recherche des quotas et politiques applicables. Les prix ci-dessous constituent uniquement une ancienne hypothèse comparative, non un devis de déploiement. Ils devront être recalculés pour la région effectivement disponible.

| Ressource | Dimension indicative | Tarif / hypothèse | Prévision pour 12 h |
|---|---|---|---:|
| VM APP | 1 × Standard_B2ms, 2 vCPU / 8 GiB | environ 0,096 USD/h | 1,15 USD |
| VM TEST | 1 × Standard_B2s, 2 vCPU / 4 GiB | environ 0,048 USD/h | 0,58 USD |
| Disques OS | SSD Standard 64 et 32 GiB | selon SKU, durée et transactions ; persistent tant qu'ils existent | À chiffrer |
| VNet, subnets, NSG | 1 VNet / 2 subnets / 2 NSG | vérifier les composants facturés : transfert, IP et télémétrie | À chiffrer |
| IP publique administrative | Au plus 1 IP si indispensable, standard | prix régional et durée d'allocation | À chiffrer |
| Blob LRS | 1 compte, quelques conteneurs privés, jeu de données fictif <1 GiB initialement | volume, opérations, écriture/lecture | À chiffrer |
| Log Analytics / Sentinel | 1 workspace, rétention minimale adaptée ; objectif initial <0,5 Go/j | essai potentiel à vérifier, facturation selon ingestion et fonctionnalités | À chiffrer |
| Logic Apps Consumption | 3 playbooks, tests limités | quantité d'actions/connecteurs, même pendant l'essai Sentinel | À chiffrer |
| VNet flow logs | 1 VNet, période et stockage limités | volume et éventuelle analyse payante | À chiffrer |
| Key Vault | Seulement si besoin, opérations limitées | tarif selon opérations | À chiffrer |

**Sous-total calcul indicatif pour deux VMs actives 12 heures : 1,728 USD (environ 1,73 USD), hors tout autre service.** Ce sous-total n'est pas la facture totale et ne valide pas la disponibilité de ces SKU. Le coût des autres lignes est indéterminé jusqu'à la vérification. Le projet peut nécessiter plusieurs séances ; recalculer les jours de ressources persistantes.

Microsoft documente un essai Sentinel sur un nouvel espace éligible : jusqu'à 10 Go/j de journaux Analytics pendant 31 jours. Les fonctionnalités d'automatisation, services annexes et usages hors limite peuvent être facturés. Ne pas activer l'essai avant vérification du tenant et de la date de fin.

## Garde-fous

- Configurer un budget avec alertes à 50 %, 80 % et 100 % si supporté ; **les budgets sont des alertes, pas un plafond technique**.
- Vérifier coût observé, ingestion, durée restante du crédit et quotas avant chaque déploiement significatif et après chaque séance.
- Désallouer les VM lorsqu'elles ne sont pas utilisées (pas simplement arrêter le système invité). Les disques, stockage et IP peuvent continuer de coûter. Vérifier la désallocation.
- Ne pas créer d'AKS payant, Bastion, NAT Gateway, Defender payant, IP supplémentaire ou rétention étendue sans besoin validé et estimation.
- Préparer un plan de destruction contrôlée et un export des preuves ; exécuter un `terraform destroy` uniquement après accord explicite et revue du périmètre.
- Ne pas supposer la gratuité d'une licence Entra, Defender ou Sentinel ; si une source de logs requiert une licence absente, documenter cette limite et proposer une alternative approuvée.

## Références

- https://azure.microsoft.com/en-us/free/students/
- https://azure.microsoft.com/en-us/pricing/calculator/
- https://learn.microsoft.com/en-us/azure/sentinel/billing
- https://learn.microsoft.com/en-us/azure/cost-management-billing/costs/quick-create-budget-bicep
- https://azure.microsoft.com/en-us/pricing/details/managed-disks/
- https://whichvm.com/azure/b2ms et https://whichvm.com/azure/b2s (indications non contractuelles au 23 décembre 2026).

## Mise a jour - regions et services proposes

La politique de localisation de l'abonnement autorise cinq regions : Germany West Central, Italy North, Norway East, France Central et Spain Central. West Europe est hors liste ; les anciennes estimations ne sont pas un devis. La registration Compute etait toujours en cours et aucun SKU/quotas valides n'est confirme. Recalculer avant approbation. Le code de monitoring propose un cap journalier de 1 Go (mesure de protection d'ingestion et non plafond financier, susceptible d'interrompre les detections). LAW, Sentinel, export Activity Log et stockage sont desactives par defaut ; aucune creation/cloud facturation effectuee.


## Preparation du chiffrage compute

Le script `scripts/setup/quote-compute.ps1` propose une recherche par region et SKU dans Azure Retail Prices, non-Spot, calcul Linux uniquement. Les montants reels n'ont pas encore ete obtenus. La nouvelle option compute propose deux IPv4 Standard (et non une seule), deux disques OS et deux VM ; verifier tous ces postes et les couts permanents avant accord. Les autres services et export de journaux restent opt-in. Aucun apply n'a ete execute.


## Chiffrage compute observe - Italy North

Capture `C007-azure-compute-prices.png` : prix catalogue USD, produits Virtual Machines Basv2 Series (non Cloud Services, non Spot). APP Standard_B2as_v2 : 0,0862 USD/h, 1,0344 USD/12h. TEST Standard_B2als_v2 : 0,0431 USD/h, 0,5172 USD/12h. Total calcul : 0,1293 USD/h, 1,5516 USD/12h. Les tarifs ne sont pas la facture finale. Les deux IPv4 Standard, SSD 64/32 GiB, operations/stockage Blob, transfert, LAW/Sentinel et Logic Apps restent a chiffrer. Prix non encore approuve par utilisateur. Aucune ressource creee. Les ressources persistantes continuent potentiellement de couter apres desallocation des VM.


## Cout des postes annexes observe

Catalogue regional Italy North (capture C007bis et retour CLI). Deux disques Standard SSD LRS : E4 32 GiB 2,40 USD/mois, E6 64 GiB 4,80 USD/mois, soit environ 0,1184 USD pour 12 h sur la base indicative de 730 h/mois. Deux IPv4 Standard statiques : 0,005 USD/h/IPv4, soit 0,12 USD pour 12 h. Total de ces postes avec calcul VM : ~1,79 USD pour 12 h, sans transactions, trafic, log analytics, SIEM, autres couts. Blob Hot LRS premier palier 0,0192 USD/GB/mois, ecriture 0,053 USD/10 000 operations catalogue. Prix Log Analytics observe 2,99 USD/GB apres palier affiche, mais ce prix seul ne constitue pas le cout combine Sentinel et Log Analytics. Pas de tarif Sentinel valide. Microsoft documente un essai d'un workspace eligible : 31 jours, 10 GB/j Analytics, limite de 20 workspaces par tenant. Verifier eligibilite dans le portail ; aucun engagement a la gratuite. Cap LAW 1 GB/j propose, pas un plafond de facturation. Enveloppe 20 USD proposee pour jour 1, demande d'autorisation utilisateur en cours. Pas d'apply et aucune depense projet confirmees.


## Approbation du 23 decembre 2026

Yassine a explicitement approuve le plan de 25 ressources et une enveloppe jour 1 de 20 USD (sur 100 USD de credit confirme avant deploiement). L'enveloppe est un objectif de controle, pas un plafond Azure technique. Il confirme que l'abonnement est dedie au projet et autorise l'export Activity Log de l'abonnement, a ajouter apres validation du premier plan. Il faut verifier l'activation/duree de l'essai Sentinel et les couts dans Cost Management apres creation, desallouer les VM hors utilisation, ne pas activer de services payants supplementaires sans estimation et validation.
