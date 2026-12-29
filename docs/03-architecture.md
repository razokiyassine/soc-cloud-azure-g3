# Architecture proposée — décision à valider

## Contexte

Un SOC (Security Operations Center) surveille les événements provenant des ressources du laboratoire, détecte les comportements suspects, organise l'investigation et déclenche des actions de réponse contrôlées. L'énoncé accepte Azure for Students ; sa pile Wazuh/Elastic/OpenSearch est recommandée mais pas imposée explicitement comme unique choix. Le choix Sentinel/KQL/Logic Apps doit être justifié et, idéalement, confirmé par l'encadrant.

## Cinq couches

```mermaid
flowchart TB
  PC[PC Windows : Git / Terraform / Azure CLI] -->|Administration authentifiée| ARM[Azure Resource Manager]
  subgraph RG[Azure : groupe de ressources du laboratoire]
    subgraph VNET[VNet isolée]
      TEST[VM TEST - Linux / outils autorisés]
      APP[VM APP - Linux / K3s]
      WEB[Application conteneurisée]
      DB[PostgreSQL privé]
      TEST -->|Tests internes| WEB
      APP --> WEB
      WEB --> DB
    end
    BLOB[Blob Storage privé et objets fictifs]
    TEST --> BLOB
    ARM --> VNET
    ARM --> BLOB
    MON[Azure Monitor / AMA / DCR / diagnostics]
    LAW[Log Analytics Workspace]
    SIEM[Microsoft Sentinel : KQL / règles / incidents / Workbooks]
    SOAR[Logic Apps : approbation / actions / vérification]
    TEST --> MON
    APP --> MON
    BLOB --> MON
    ARM --> MON
    MON --> LAW --> SIEM --> SOAR
    SOAR -->|Actions limitées et approuvées| RG
  end
  ENTRA[Microsoft Entra ID + Azure RBAC] --> ARM
  ENTRA -. Si disponible : journaux .-> LAW
```

## Choix proposés et rôle

| Composant | Rôle et justification | Variante / limite |
|---|---|---|
| Azure for Students | Fournisseur Cloud IaaS/PaaS avec crédits ; aucun serveur local requis | Vérifier restrictions académiques et quotas |
| Terraform | IaC (Infrastructure as Code) : décrit les ressources reproductibles, plan avant application | Ansible uniquement si nécessaire pour la configuration système ; cloud-init possible sur ces deux VM |
| VNet, 2 sous-réseaux, NSG | Séparation réseau entre VM TEST et VM APP ; autoriser strictement les flux nécessaires | Aucun accès public à la base, API K3s ou app vulnérable ; SSH par clé depuis IP approuvée ou commande d'administration sécurisée |
| VM APP Linux, Standard_B2ms (2 vCPU/8 GiB) | Héberge K3s, application et PostgreSQL ; mémoire pour les tests de laboratoire | Quota/région à vérifier ; taille alternative équivalente si capacité insuffisante |
| VM TEST Linux, Standard_B2s (2 vCPU/4 GiB) | Exécute les tests, les audits et l'administration du labo | Ne pas attaquer de tierce ressource |
| K3s/containerd | Kubernetes léger et moteur de conteneurs ; plus économique qu'un cluster managé pour un exercice | Single-node, non haute disponibilité ; activer audit API et durcissement |
| PostgreSQL | Persistance d'une vraie application de test ; accès uniquement interne et données fictives | PaaS Azure Database non requis si coût/temps ; journaliser les opérations pertinentes |
| Azure Blob Storage LRS | Stockage objet et journaux/objets fictifs ; accès privé, HTTPS, RBAC et conditions ABAC si possible | Pas de lecture anonyme, pas de secret Git, autorisations de données distinctes du management plane |
| Entra ID + RBAC + identité managée | Gestion des droits humains/applicatifs et authentification sans clé statique | Créer les identités humaines seulement si permissions disponibles ; pas de modification du compte principal |
| Azure Activity Log et Resource Logs | Événements des opérations ARM et du data plane Blob | Entra SignInLogs/AuditLogs soumis à accès/licence ; pas de promesse de collecte avant test |
| Azure Monitor Agent et DCR | Collecte Syslog et journaux applicatifs/K3s/DB via fichiers adaptés | La collecte de fichiers exige tables adaptées et preuve d'ingestion ; ne pas confondre événements Kubernetes et audit Kubernetes |
| Virtual Network Flow Logs / Network Watcher | Télémétrie réellement issue du trafic réseau ; NSG flow logs historiques ne sont plus créables | Valider ingestion et coût, limiter le volume. À défaut, télémétrie réseau hôte réellement collectée, avec accord |
| Log Analytics | Stockage, recherche et analyse des logs centralisés | Prévoir quotas, rétention et minimisation pertinents |
| Sentinel / KQL | SIEM (Security Information and Event Management) cloud natif ; requêtes de corrélation, incidents, tableaux de bord | Alternative Wazuh/Elastic plus auto-hébergée et lourde ; choix Sentinel soumis à disponibilité et confirmation académique |
| Logic Apps Consumption | SOAR (Security Orchestration, Automation and Response) avec exécutions à la demande | Les exécutions et connecteurs peuvent coûter ; approbation humaine avant le confinement, identité au moindre privilège |
| Git/GitHub | Versionner et reproduire sans état Terraform ou secrets | Dépôt initial privé créé par Yassine ; revue avant publication |
| Checkov/Trivy/Conftest | Vérifier code IaC, images et politiques avant déploiement et après corrections | Utilisation et versions à valider ; intégration progressive |

## Sécurité, validations et limites

**État du préflight :** West Europe est visible dans l'abonnement, mais les tailles B2ms/B2s prévues y sont actuellement interdites (`NotAvailableForSubscription`). La région et les SKU finaux restent à sélectionner. Le socle Terraform les laisse paramétrables. Un mode de sortie Internet explicite (IP publique avec NSG restrictif ou NAT Gateway) devra être choisi et chiffré avant création des VM privées, car le socle désactive le mode sortant implicite.

- Environnement pédagogique, vulnérabilités contrôlées et non exposées publiquement. Tester les configurations risquées sur des manifestes statiques, un namespace témoin ou des ressources jetables.
- Séparer permissions Azure (ARM) et permissions sur données Blob ; appliquer le moindre privilège, sans donner de rôle permanent élevé au compte principal.
- Conserver les journaux centraux actifs, horodatage UTC et données fictives ; distinguer données réelles du labo et données synthétiques.
- Trois playbooks proposés : retrait d'une attribution IAM de test, confinement d'une VM réseau témoin, retrait/restauration contrôlés d'un droit Blob de test. Chaque run doit produire incident/ticket, notification, approbation, action et vérification. Aucun droit de confinement hors périmètre.
- Prévoir un premier flux complet très tôt : événement Activity Log → KQL → règle → incident → réponse. Puis étendre les sources, les règles et la couverture.
- Les prix, quotas, droits et capacité de collecte doivent être confirmés dans le tenant avant déploiement.

## Sources techniques vérifiées pour le cadrage

- Microsoft Learn : https://learn.microsoft.com/en-us/azure/sentinel/billing
- Microsoft Learn : https://learn.microsoft.com/en-us/azure/azure-monitor/vm/data-collection-log-text
- Microsoft Learn : https://learn.microsoft.com/en-us/azure/azure-monitor/agents/data-collection-rule-azure-monitor-agent
- Microsoft Learn : https://learn.microsoft.com/en-us/azure/network-watcher/nsg-flow-logs-overview
- Documents pédagogiques : énoncé officiel p. 1–5, cours p. 1–128, TP p. 1–83.

## Mise a jour technique - IaC preparee

- Regions autorisees constatees : Germany West Central, Italy North, Norway East, France Central, Spain Central. Quotas et SKU non confirmes ; Compute encore en cours d'enregistrement.
- Le socle Terraform AzureRM 5.16.0 valide localement inclut en options Log Analytics (PerGB2018, retention 30 jours, cap d'ingestion propose de 1 Go/j), Sentinel et compte de stockage Blob LRS. Aucune option n'est activee par defaut.
- Blob : endpoint DNS public avec pare-feu `Deny` par defaut et exceptions pour les deux sous-reseaux Service Endpoint ; ce n'est PAS un Private Endpoint. Acces anonyme et Shared Key desactives ; RBAC donnees a implementer/tester. Diagnostics Blob lecture/ecriture/suppression vers Log Analytics si active. Export Activity Log a la portee abonnement uniquement avec accord explicite.
- Ce code a passe `terraform validate`, pas un test sur Azure. Les VM, K3s, application, IAM et collecte effective restent a implementer et tester.


## Proposition de connectivite explicite des VM (a approuver)

Le code compute est opt-in. Deux IPv4 publiques Standard attachees aux NIC sont proposees pour les connexions sortantes, a la place d'un NAT Gateway. TEST accepte SSH depuis l'IPv4 /32 du poste administrateur uniquement. APP accepte SSH et TCP/30080 exclusivement depuis l'IP privee TEST ; aucun flux entrant public autorise. Une IP publique n'est pas une IP privee, meme quand son entree est interdite : la verification des flux NSG fait partie des tests obligatoires. Administration APP par SSH ProxyJump via TEST, sans copie de cle privee sur les VM. La seconde IPv4 constitue un changement par rapport a l'ancienne hypothese d'une seule IP ; choix et cout a approuver. OS Ubuntu 22.04 LTS Gen2, version a confirmer en region et epingler, 64/32 GiB Standard SSD LRS, identites managées. Code valide localement, pas de deploiement.


## Jalon de selection et collecte hote

Italy North et Norway East ont fourni deux SKU compatibles et quotas suffisants pour la paire Basv2. Italy North est proposee pour le premier plan : VM APP Standard_B2as_v2, VM TEST Standard_B2als_v2, quota regional 6/4 et famille Basv2 10/4. La documentation Microsoft Sentinel confirme une disponibilite geographique en Italy North ; le deploiement et billing pour notre abonnement restent a valider. Collecte Syslog ajoutee via AMA et DCR vers le workspace unique, pour les VMs et de futurs messages applicatifs explicitement configures. La regle n'est pas une preuve d'ingestion et ne collecte pas encore automatiquement les fichiers Kubernetes, PostgreSQL ou reseau.


## Limite constatee en execution : adressage pods

Les pods observes utilisent 10.42.0.7 et 10.42.0.8. Le CIDR pod K3s par defaut 10.42.0.0/16 recouvre la plage du VNet Azure ; le bloc actuellement alloue au noeud (10.42.0.0/24) ne recouvre pas les sous-reseaux VM 10.42.10.0/24 et 10.42.20.0/24. Ce recouvrement global n'est pas un design cible robuste. Pour un futur redeploiement propre, choisir des CIDR Kubernetes non chevauchants, verifier les routes et adapter les tests ; aucune migration a chaud improvisee sur le PVC existant.