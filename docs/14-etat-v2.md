# État d'avancement et validation V2

Dernières preuves du laboratoire : 26 décembre 2026. Les états ci-dessous décrivent les résultats historiques, non une interrogation actuelle d'Azure.

## Contrôles et résultats

| Composant | Preuve observée | Limite |
|---|---|---|
| Sauvegarde PostgreSQL | 20 lignes avant, 20 restaurées, 20 après ; permissions conservées ; dump exporté indépendamment, SHA-256 vérifié | Pas de restauration complète de VM |
| ABAC | APP accède au conteneur dédié ; TEST lit le préfixe autorisé, refus des autres préfixes et écritures | Identités techniques, pas de gestion tenant humain |
| Key Vault | RBAC, accès autorisés/refusés et deux versions d'un secret synthétique | Audit VaultGet observé ; opérations Secret non observées dans le workspace |
| Azure Policy | 3/3 conformes : accès blob public désactivé, Shared Key désactivée, HTTPS exigé | Effet Audit uniquement ; pas de blocage Deny |
| Defender for Cloud | Foundational CSPM ; 11 ressources évaluées, Secure Score 54–55 % selon vue | Pas de plan Defender CSPM premium ; recommandations non toutes évaluées |
| Bastion | SKU Developer provisionné | Session SSH non validée suite au refus ACL ; pas de suppression SSH |
| VNet Flow Logs | Identité dédiée, stockage privé, 3 jours ; 56 blobs, 8 421 106 octets observés et écritures réussies | Contenu des tuples non vérifié |
| Traffic Analytics | Activé, intervalle 60 min | Aucune ligne observée ; désactivation non confirmée lors du dernier contrôle |
| Auditd Linux | Deux types d'événements synthétiques collectés dans Syslog ; R22/R23 avec incidents | Portée volontairement limitée aux objets de test |
| Windows | VM 2 vCPU/4 GiB, AMA + DCR, Sysmon signé ; collecte de 3 échecs 4625 et 1 processus Event ID 1 | Pas d'EDR complet ; désallocation demandée, état final non relu |
| SOAR | 3/3 diagnostics WorkflowRuntime configurés ; PB01/PB02 ont créé commentaire et tâche sur incident Windows | Pas de données WorkflowRuntime confirmées ; réception email V2 non corroborée |
| Threat Intelligence | Source HTTP 404 privée réellement observée dans Syslog | Indicateur natif non confirmé ; R27 non déployée |

## Nouvelles règles

| ID | Événement | État |
|---|---|---|
| R16 | Attachement d'une identité managée | Déployée, incident non confirmé |
| R17 | Appel de récupération d'identifiants sensibles (métadonnées) | Incident observé, pas de preuve de vol de secrets |
| R22 | Exécution de programme surveillé Auditd | Incident observé |
| R23 | Modification de fichier surveillé Auditd | Incident observé |
| R25 | Au moins trois échecs Windows 4625 par hôte en 15 minutes | Incident observé |
| R26 | Processus synthétique Sysmon Event ID 1 | Incident observé |
| R27 | Correspondance IOC privé synthétique / HTTP 404 | Définition préparée uniquement |

Les alertes V2 ne sont pas toutes reliées au test le plus récent : ne pas en déduire le MTTD, ni un taux de détection global. Les fenêtres V1 et V2 ne doivent pas être fusionnées. Les preuves originales non anonymisées restent conservées localement.

## Travaux non terminés

Validation native TI, R16, journaux Key Vault/Logic Apps, Traffic Analytics et Bastion ; actualisation éventuelle du Workbook, de la vidéo et du rapport. Entra ID/MFA tenant, Defender CSPM premium, WAF, firewall dédié, EDR complet, haute disponibilité et déploiement multi-nœuds ne sont pas présentés comme réalisés.
