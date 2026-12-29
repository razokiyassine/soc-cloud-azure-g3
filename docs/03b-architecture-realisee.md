# Architecture réalisée — SOC Cloud G3

**État vérifié au 23/12/2026, après validation des trois playbooks SOAR.** Ce document remplace les hypothèses techniques initiales de `03-architecture.md` pour la description de l'infrastructure déployée. Les composants en pointillé restent à tester ou à réaliser. La revue par les étudiants et l'encadrant demeure nécessaire.

## 1. Les cinq couches fonctionnelles

```mermaid
flowchart TB
  subgraph L1[1 - Infrastructure et sources]
    subgraph VNET[Italy North - VNet 10.42.0.0/16]
      TEST[VM TEST / snet-test / 10.42.20.4]
      APP[VM APP / snet-app / 10.42.10.4]
      K3S[K3s / namespace soc-lab]
      WEB[Web Python / NodePort 30080]
      DB[PostgreSQL / ClusterIP 5432 / PVC]
      TEST -->|NSG TCP 22 et 30080| APP
      APP --> K3S --> WEB -->|NetworkPolicy / SQL| DB
    end
    BLOB[Azure Blob LRS / lab-data et lab-reports]
    ARM[Azure Resource Manager / Entra ID / RBAC]
    APP -->|OAuth MI / Storage endpoint| BLOB
    TEST -->|OAuth refuse par RBAC| BLOB
  end
  subgraph L2[2 - Collecte et centralisation]
    AMA[Azure Monitor Agent / DCR Linux]
    FORWARD[Forwarder local JSON vers Syslog]
    LAW[Log Analytics / retention 30 jours]
    TEST --> AMA
    APP --> AMA
    WEB --> FORWARD
    DB --> FORWARD
    K3S --> FORWARD
    FORWARD --> AMA --> LAW
    ARM -->|Activity Log| LAW
    BLOB -->|StorageBlobLogs| LAW
    FLOW[Flux VNet - a integrer] -.-> LAW
  end
  subgraph L3[3 - Analyse et detection]
    SIEM[Microsoft Sentinel / 15 regles KQL]
    ALERT[Alertes et incidents reels]
    TI[Threat Intelligence - a integrer]
    LAW --> SIEM --> ALERT
    TI -.-> SIEM
  end
  subgraph L4[4 - Visualisation et investigation]
    WB[Workbook / sept panneaux]
    ANALYST[Analyste SOC / triage]
    LAW --> WB --> ANALYST
    ALERT --> ANALYST
  end
  subgraph L5[5 - Reponse et orchestration]
    SOAR[Logic Apps Consumption / PB01-PB03]
    MAIL[Office 365 Outlook / boite autorisee]
    ANALYST -->|Declenchement manuel autorise| SOAR
    SOAR -->|PB01 notification| MAIL
    SOAR -->|PB01 commentaire / PB02 tache / PB03 trace| ALERT
    SOAR -->|PB03 deny temporaire TCP 30080 puis restauration| APP
  end
```

La segmentation des VM est indépendante de celle des conteneurs. Les NSG protègent les sous-réseaux Azure et les NetworkPolicies limitent les flux Kubernetes au niveau des pods ; leur efficacité a été vérifiée avec des requêtes depuis TEST et un pod non autorisé. L'application n'est pas présentée comme un service web HTTPS de production : HTTP privé est utilisé pour le laboratoire.

## 2. Inventaire Azure et workload

| Élément | Identifiant / caractéristique | Statut vérifié |
|---|---|---|
| Groupe de ressources | `rg-soc-cloud-g3`, `italynorth` | C010, C026 |
| Réseau | `vnet-soc-cloud-g3`, 10.42.0.0/16 | C017, C027 |
| Sous-réseau APP, NSG | `snet-app` 10.42.10.0/24, `nsg-app-soc-cloud-g3` | Flux testés |
| Sous-réseau TEST, NSG | `snet-test` 10.42.20.0/24, `nsg-test-soc-cloud-g3` | Flux testés |
| VM APP | `vm-app-soc-cloud-g3`, Standard_B2as_v2 (2 vCPU/8 GiB), Ubuntu 22.04, 64 GiB SSD Standard | K3s Ready, C012 |
| VM TEST | `vm-test-soc-cloud-g3`, Standard_B2als_v2 (2 vCPU/4 GiB), Ubuntu 22.04, 32 GiB SSD Standard | Tests C017, C021 |
| K3s | v1.37.3+k3s1, containerd, mono-noeud, audit API, chiffrement des secrets activé | C012 |
| Web | `soc-web:1.0.1`, UID 10001, liveness/readiness et permissions réduites | C014, C017 |
| DB | PostgreSQL 16, ClusterIP, PVC local-path 1 GiB, compte applicatif SELECT/INSERT | C017 |
| Blob | `stsoccloudg300000000`, LRS, HTTPS, firewall défaut Deny, service endpoints, Shared Key et anonymous désactivés | C018, C019 |
| Collecte | `dcr-linux-soc-cloud-g3`, Azure Monitor Linux Agent sur deux VM | C013, C015 |
| SIEM | `law-soc-cloud-g3-00000000`, Sentinel, 15 règles | C020, C022, évaluation finale |
| Workbook | `SOC Cloud G3 - Supervision et incidents`, 7 requêtes vérifiées | C024 |
| SOAR | `la-soc-cloud-g3-notify`, `la-soc-cloud-g3-ticket`, `la-soc-cloud-g3-containment` ; Logic Apps Consumption | C035, C037–C041 |

Les deux IP publiques Standard servent notamment à fournir une sortie explicite. L'IP publique de APP ne signifie pas que l'application est accessible depuis internet : le NSG interdit toute entrée publique, tandis que TEST autorise exclusivement SSH depuis l'IPv4 /32 administrateur. On ne publie pas ces adresses dans la documentation publique. Azure Run Command a permis l'administration lorsque le changement dynamique de l'IP du poste empêchait SSH.

## 3. Matrice des flux et preuves

| Source | Destination | Protocole / port | Politique | Preuve |
|---|---|---|---|---|
| Administrateur /32 | TEST | TCP 22 | Autorisé uniquement depuis /32 ; Run Command alternatif | SSH vérifié ; IP variable |
| TEST 10.42.20.4 | APP 10.42.10.4 | TCP 22, 30080 | Autorisé | C017 |
| TEST | APP | TCP 6443, 5432 | Refus NSG | C017 |
| APP | TEST | TCP 22 (et nouvelles connexions vers sous-réseau TEST) | Refus sortant | C017 |
| Web pod | PostgreSQL service | TCP 5432 | NetworkPolicy, droits SQL limités | HTTP 200/401 et lignes DB, C017 |
| Pod non autorisé | DB service et DB pod | TCP 5432 | Refus NetworkPolicy | C017 |
| APP identité managée | lab-data | HTTPS / OAuth | Blob Data Contributor limité à ce conteneur | 200/201/202, intégrité C018 |
| APP identité managée | lab-reports | HTTPS / OAuth | Refus 403 | C018 |
| TEST identité managée / anonyme | Blob | HTTPS | Refus 403/401 | C018 |
| AMA et diagnostics | Workspace | TLS / service Azure | Collecte authentifiée | C013, C015, C019 |
| Logic App PB03 | NSG APP | ARM HTTPS | Rôle custom limité au NSG APP, refus temporaire TEST vers APP TCP/30080 | C038, C039 ; flux autorisé, bloqué, restauré |
| Logic Apps PB01/PB02/PB03 | Incident Sentinel | ARM HTTPS | Identités managées, rôle Sentinel Responder limité au workspace | Commentaire et tâche vérifiés, C037, C039 |
| Logic App PB01 | Outlook | Connecteur Office 365 | Connexion OAuth autorisée par l'opérateur | Email reçu, C040, C041 |

## 4. Justification comparative et limites

| Choix | Alternative considérée | Arbitrage |
|---|---|---|
| Azure for Students | AWS/GCP, cloud privé | Crédit et disponibilité imposés par le contexte ; Azure Activity, Blob et Sentinel intégrés, mais régions/quotas académiques contraints. |
| Terraform AzureRM | ARM/Bicep, console | Code versionnable et plan d'impact ; reproductibilité meilleure que clics seuls. Le state local contient des données sensibles et reste privé. Les scripts Linux assurent la configuration OS/workloads hors Terraform. |
| K3s mono-noeud | AKS, Docker Compose | Kubernetes complet, audit et NetworkPolicies avec coût VM réduit ; pas de plan de contrôle redondant, disponibilité limitée. Compose ne répondrait pas à l'exigence Kubernetes. |
| PostgreSQL en pod | Azure Database for PostgreSQL | DB réelle privée avec PVC et journaux, pas un service DB managé supplémentaire ; administration/sauvegardes à notre charge. |
| Service endpoint Blob + RBAC | Private Endpoint, clés statiques | Contrôle de réseau et de données sans coût ni DNS privés supplémentaires ; endpoint DNS public avec firewall restrictif, pas un Private Endpoint. Identité managée évite les clés dans l'application. |
| Sentinel + Log Analytics | Wazuh/Elastic/Splunk autohébergés | Corrélation KQL, incidents natifs et sources Azure intégrés, administration d'un serveur SIEM évitée ; coûts d'ingestion, dépendance tenant/éditeur et portabilité des règles à traiter. |
| Workbook | Grafana autonome | Visualisation directe des tables déjà collectées, pas de base de dashboard supplémentaire ; limites de présentation et d'accès Azure. |
| Logic Apps Consumption | SOAR auto-hébergé / script local | Paiement par run/action selon tarification applicable, identité managée et historique d'exécution ; trois workflows manuels via HTTPS signé, email Outlook reçu. Déclenchement natif Sentinel non démontré. |

### Limites à conserver dans le rapport

1. CIDR global des pods K3s 10.42.0.0/16 recouvre le VNet ; le bloc actuellement utilisé 10.42.0.0/24 ne recouvre pas les sous-réseaux VM, mais la conception devra utiliser un CIDR pod non chevauchant lors d'un futur redéploiement. Ne pas migrer à chaud avant sauvegarde.
2. Collecte : AzureActivity donne la visibilité management/IAM Azure, mais les logs de connexion Entra ne sont pas prouvés ; StorageBlobLogs est distinct des journaux de flux IP. Le VNet Flow Logs et l'enrichissement Threat Intelligence restent à démontrer.
3. Les 15 scénarios de règle ont été validés dans un environnement contrôlé, non sur un dataset représentatif de production. Les incidents ne prouvent pas une compromission réelle. Les 0/15 matchs de baseline ne constituent pas un taux de faux positifs généralisable.
4. Pas de haute disponibilité, ni de plan de sauvegarde/restauration DB testé, ni d'API Kubernetes exposée publiquement. Les durcissements appliqués réduisent le risque, sans remplacer un audit complet de vulnérabilités.
5. Les trois playbooks sont fonctionnels, déclenchés manuellement par un analyste autorisé. Le confinement testé bloque uniquement TEST→APP TCP/30080 pendant deux minutes puis restaure le flux ; il ne constitue pas une quarantaine intégrale d'une VM. Le connecteur Outlook nécessite une autorisation OAuth manuelle et sa synchronisation Terraform doit être contrôlée avant tout nouvel apply.

## 5. Références techniques

- Azure VNet : https://learn.microsoft.com/en-us/azure/virtual-network/virtual-networks-overview
- Modèle de responsabilité partagée : https://learn.microsoft.com/en-us/azure/security/fundamentals/shared-responsibility
- Microsoft Sentinel : https://learn.microsoft.com/en-us/azure/sentinel/overview
- Azure Logic Apps : https://learn.microsoft.com/en-us/azure/sentinel/automation/authenticate-playbooks-to-sentinel
- Documentation et preuves locales : manifests `kubernetes/`, code `infrastructure/terraform/`, `results/detection-summary.md`, `00-enonce-conformite.md`.
