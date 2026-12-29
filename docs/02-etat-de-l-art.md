# État de l'art — sécurité et supervision dans le Cloud

**Projet SOC Cloud G3 — EMSI, 5e année, décembre 2026**

Version de travail, à relire par le groupe et intégrer au rapport de 5 à 10 pages consacré à l'état de l'art. Les références sont institutionnelles et la comparaison distingue les fonctions effectivement testées des extensions envisagées.

## 1. Cloud computing et responsabilité partagée

Le Cloud permet de consommer des ressources de calcul, de réseau, de stockage ou des services applicatifs à la demande. Les entreprises peuvent accélérer un déploiement et adapter la capacité à leurs besoins, mais cette souplesse augmente la fréquence des changements de configuration. Une plateforme peut être correctement protégée au niveau physique et néanmoins contenir une application vulnérable, une identité trop privilégiée ou un service exposé. La sécurité doit donc être pensée dès la conception, et non ajoutée après un incident.

Le modèle de responsabilité partagée [1] répartit les obligations entre le fournisseur et le client. Dans un environnement IaaS, le fournisseur protège les centres de données, le matériel et la couche d'hyperviseur ; l'organisation reste responsable du système invité, des applications, des données, des accès et de la configuration réseau logique. En PaaS, une partie de l'administration du système et du service est transférée au fournisseur, mais les permissions, les données, le code et les paramètres du service restent des responsabilités essentielles du client. Dans un SaaS, l'utilisateur ne maintient généralement pas l'infrastructure applicative, mais il doit encore sécuriser ses comptes, ses autorisations et l'usage de ses données.

| Modèle | Exemple | Responsabilité principale de l'organisation |
|---|---|---|
| IaaS | Azure VM Linux | OS invité, correctifs, applications, NSG, identités et données |
| PaaS | Azure Blob Storage, Log Analytics | Paramètres réseau, droits de données, rétention et exploitation |
| SaaS | Suite collaborative Microsoft 365 | Identités, accès, règles de partage et usage des informations |

Dans notre laboratoire, les VM Ubuntu et K3s relèvent d'une logique IaaS : nous installons le cluster, les composants applicatifs, la collecte et une partie du durcissement. Le stockage Blob et la plateforme de journaux sont des services gérés. Nous n'avons pas à administrer leurs serveurs physiques, mais devons contrôler le pare-feu du compte, les permissions des identités managées, les diagnostics et la conservation des données. L'usage d'Azure ne garantit donc pas automatiquement la sécurité des workloads.

Cette répartition justifie la combinaison de contrôles préventifs et détectifs. Les NSG et les NetworkPolicies empêchent certains flux ; la limitation du rôle de l'application protège PostgreSQL et Blob ; les traces d'authentification, d’administration et de stockage permettent de découvrir les événements qui nécessitent une analyse. La responsabilité inclut également le processus de réponse : une mesure automatique susceptible d'interrompre un service doit être autorisée, limitée et réversible.

## 2. Menaces Cloud et surface d'attaque

Le rapport CSA Top Threats 2024 [2] met notamment en avant la mauvaise configuration et le contrôle insuffisant des changements, les problèmes d'identity and access management, les API non sécurisées, les risques de développement et de dépendances, la divulgation accidentelle et le manque de visibilité. Ces familles sont particulièrement pertinentes lorsque l'infrastructure est administrée par des API, des outils d'infrastructure as code et des identités non humaines. La menace n'est pas toujours une exploitation logicielle sophistiquée : une règle réseau trop permissive ou un rôle de stockage excessif peut suffire à exposer un actif.

La surface de risque du Cloud comprend deux plans. Le **control plane** reçoit des requêtes de gestion telles que créer une VM, changer une règle NSG ou affecter un rôle. Le **data plane** traite l'utilisation effective du service, par exemple lire un objet Blob ou modifier une ligne de base de données. Une attribution de droits et une lecture refusée ne sont donc pas le même événement. Pour enquêter correctement, une plateforme doit conserver les journaux des deux plans et distinguer leurs identités, opérations et horodatages.

Les accès à une application web constituent une autre surface. OWASP Top 10 [3] propose une référence pour les principaux risques applicatifs, notamment les contrôles d'accès, l'authentification, la configuration et le traitement des entrées. Une requête HTTP rejetée peut être parfaitement normale, tandis qu'une série de refus ou une réussite après plusieurs échecs mérite un examen. Une règle SIEM doit conserver le contexte et ne pas assimiler chaque refus à une compromission.

Dans un cluster Kubernetes, OWASP Kubernetes Top Ten [4] attire l'attention sur la configuration des workloads, les permissions, la chaîne d'approvisionnement, les composants du cluster et les chemins de déplacement latéral. Un pod privilégié, un token de service account inutilisé mais monté ou une permission large sur des secrets augmente le rayon d'impact d'une compromission. La réduction des permissions du pod, l'isolation réseau, les restrictions RBAC et l'audit de l'API sont des mécanismes complémentaires ; aucun ne remplace les autres.

| Risque | Exemple dans le périmètre de laboratoire | Contrôle envisagé ou réel |
|---|---|---|
| IAM excessif | Rôle de données Blob hors scope nécessaire | Identité managée, attribution minimale, test 403 |
| Mauvaise configuration réseau | Changement d'une règle NSG | Contrôle de plan IaC, Activity Log, règle R13 |
| Authentification suspecte | Échecs répétés, réussite après refus | Seuil/corrélation, règles R01/R02 |
| Abus API Kubernetes | Lecture de secret, création de pod, exec | RBAC, audit et règles R07 à R11 |
| Accès aux données | Lecture sans droit et suppression Blob | OAuth, journal data plane, R14/R15 |

Cette cartographie relie les risques généraux aux actifs réellement présents. Des risques comme la chaîne d'approvisionnement resteront à auditer plus largement ; le projet ne revendique pas une couverture exhaustive de tous les risques OWASP ou CSA.

## 3. SIEM, XDR, CSPM, CWPP et SOAR : fonctions complémentaires

Un **SIEM** (Security Information and Event Management) collecte, indexe et analyse les événements de plusieurs produits. Il permet de rechercher des traces historiques, de relier les événements à un utilisateur ou à un hôte et de générer des alertes à partir de règles. Sa valeur dépend de la qualité des sources, de leur normalisation, de leur rétention et du travail de qualification des analystes. Un SIEM ne bloque pas à lui seul tous les comportements malveillants : il peut manquer des événements non collectés ou déclencher des signaux sur des activités légitimes.

Un **XDR** (Extended Detection and Response) cherche à fournir une perspective intégrée de détection et de réponse sur plusieurs domaines, par exemple terminaux, identité, messagerie et services cloud. Le XDR apporte des capacités d'investigation et des signaux enrichis qui peuvent être consommés par un SIEM. La présence d'un SIEM natif dans un Cloud ne signifie pas que toutes les fonctions XDR sont automatiquement disponibles ou licenciées. Dans ce projet, l'accent est mis sur le SIEM et les preuves produites par les ressources du laboratoire.

Le **CSPM** (Cloud Security Posture Management) évalue la posture de sécurité des configurations et compare les ressources à des politiques ou recommandations. Il est notamment adapté aux changements de configuration et aux ressources exposées. Le **CWPP** (Cloud Workload Protection Platform) vise la protection des workloads, par exemple VM, conteneurs ou bases. Microsoft Defender for Cloud regroupe notamment CSPM et CWPP dans son approche CNAPP [5]. Activer ces services peut dépendre du plan et de la licence ; il est donc important de ne pas les compter comme déployés sans preuve de leur activation effective.

Le **SOAR** (Security Orchestration, Automation and Response) relie les outils d'analyse et de réponse via des workflows. Un playbook peut enrichir un incident, notifier un analyste, créer une tâche ou demander une approbation avant de limiter un flux réseau. Le SOAR apporte surtout de la cohérence et de la traçabilité : les étapes répétitives sont standardisées, les résultats enregistrés et les critères de sécurité documentés. Une action de confinement mal déclenchée peut elle-même provoquer une indisponibilité ; le workflow doit donc comporter un contrôle du périmètre, une décision humaine lorsque nécessaire et une restauration vérifiable.

| Catégorie | Préoccupation principale | Exemple / rôle dans le projet |
|---|---|---|
| SIEM | Corrélation et investigation des journaux | Microsoft Sentinel et KQL, validés |
| XDR | Détection et réponse multi-domaines intégrée | Extension possible, non revendiquée |
| CSPM | Évaluation continue des configurations | Analyse de posture, complément éventuel |
| CWPP | Protection des workloads en exécution | Complément à la sécurité VM/K3s |
| SOAR | Orchestration des actions et approbations | Logic Apps, tests effectifs à confirmer |

Microsoft Sentinel est un SIEM cloud natif proposant analyse, gestion d'incidents, recherche et intégration avec des mécanismes d'automatisation [6]. Le choix d'un service géré réduit le travail d'administration d'un serveur SIEM et facilite la connexion aux sources Azure. En contrepartie, les coûts dépendent notamment de l'ingestion et du service choisi, les règles KQL ne sont pas immédiatement portables sur tous les SIEM et les droits du tenant peuvent limiter certaines fonctionnalités. Une installation Wazuh/Elastic ou une autre solution serait une alternative en cas de besoin de maîtrise locale des données, mais elle implique aussi de dimensionner, sécuriser et maintenir le stockage et les moteurs de recherche.

## 4. Télémétrie, qualité des journaux et détection

La supervision commence par un inventaire des sources et des événements disponibles. Il faut définir les journaux nécessaires à la détection, les champs à conserver, les rôles autorisés à consulter les données et les conditions de rétention. Dans Azure, les événements de gestion et les diagnostics de ressources forment des sources distinctes. Sur Linux, Syslog peut contenir les événements d'authentification et les opérations locales ; Azure Monitor Agent et les règles DCR servent à acheminer les journaux sélectionnés vers un workspace. Les applications conteneurisées et PostgreSQL produisent des traces supplémentaires propres à leur activité. L'observabilité exige des sources réelles, pas seulement une simulation de fichiers de logs.

La collecte est insuffisante si le journal n'est pas exploitable. Une représentation cohérente des identifiants, de l'heure, de l'actif et du résultat de l'action facilite les recherches. Dans le laboratoire, les événements applicatifs sont structurés en JSON et les données reçues sont recherchées en KQL. Les journaux de l'audit Kubernetes renseignent sur la requête, son utilisateur, le type d'opération et parfois le code de réponse. Il faut éviter de transférer des secrets, du contenu de tokens ou des données personnelles inutiles. L'audit doit informer l'enquête sans créer lui-même une source de fuite.

Trois techniques complémentaires sont courantes. La détection par signature identifie un événement ou un motif connu. Une règle à seuil caractérise un nombre d'événements sur une fenêtre de temps, par exemple des refus de connexion répétés. Une corrélation relie plusieurs actions dans un ordre ou un contexte défini, par exemple une réussite après des refus. Ces méthodes offrent une explication simple à l'analyste. Elles ne constituent pas pour autant un modèle statistique d'UEBA complet : la taille de la fenêtre, le rythme des opérations légitimes et les délais d'ingestion influencent leur résultat.

La Threat Intelligence fournit des informations sur les menaces, par exemple des indicateurs et leur contexte. Son intérêt consiste moins à ajouter une liste d'adresses sans distinction qu'à enrichir la décision avec une provenance, une date de validité et un niveau de confiance. Une correspondance avec un indicateur est un signal d'enquête, non une preuve absolue de compromission. Dans ce laboratoire, l'enrichissement doit encore être démontré avec une source autorisée ou un indicateur de test clairement étiqueté ; une liste synthétique ne serait pas présentée comme un flux externe réel.

Enfin, l'absence de télémétrie est une information utile. Les Heartbeats vérifient la présence des agents, les volumes par source permettent de repérer un silence inhabituel et les erreurs de collecte doivent être investiguées. Le Workbook du projet met à disposition un inventaire, des volumes, des alertes et des incidents. La collecte des flux réseau VNet est une exigence distincte de la simple trace d'une modification NSG ; elle reste à réaliser et ne doit pas être confondue avec les logs de gestion.

## 5. MITRE ATT&CK Cloud et démarche de validation

MITRE ATT&CK est un référentiel de comportements adverses observés qui organise les techniques en fonction des objectifs tactiques. Les matrices Cloud/IaaS [7] aident à identifier les comportements pouvant viser les ressources et identités cloud, tandis que les plateformes Linux et Containers couvrent des activités propres aux workloads. Une tactique représente un objectif général de l'adversaire ; une technique décrit une façon d'atteindre cet objectif, et une sous-technique peut préciser cette méthode. La documentation d'une règle doit distinguer la technique associée de l'événement effectivement observé.

Le mapping est utile pour comparer une couverture de détection, mais une liste de quinze règles ne démontre pas une couverture intégrale d'ATT&CK. Par exemple, une série de refus d'authentification peut être associée à un comportement de tentative de connexion répétée sans pour autant établir l'identité ni la motivation de l'utilisateur. Une création de rôle Azure ou une modification NSG peut être autorisée, comme lors du scénario de laboratoire. L'alerte est alors correcte en tant que signal, mais la qualification doit tenir compte du contexte administratif et de l'approbation.

La démarche expérimentale du projet consiste à définir une condition, un événement attendu et un contrôle négatif avant l'exécution. Le groupe réalise ensuite uniquement des opérations contrôlées sur ses propres ressources. Les requêtes KQL sont exécutées, les sorties comparées aux horodatages des scénarios et les alertes associées recherchées dans les incidents du SIEM. Un registre détaillé permet de conserver les résultats, y compris une règle incomplète ou un retard. Les opérations temporaires de test sont nettoyées afin que la validation ne devienne pas elle-même une source de risque.

Les indicateurs mesurés incluent les règles validées sur le jeu de tests, la part des fenêtres normales qui ont produit un match et le délai entre événement et alerte. Ce dernier n'est ni le temps de qualification ni le temps de résolution d'un incident. Une moyenne peut masquer des cas plus lents ; les valeurs minimales et maximales doivent accompagner le résultat. Les fenêtres de référence ne représentent pas à elles seules une population normale de production, et plusieurs règles peuvent partager un même scénario. Un taux observé de 0 % sur quinze contrôles ne doit donc jamais être extrapolé à l'ensemble des utilisateurs ou des activités futures.

La campagne du 23 décembre a validé quinze règles et produit seize alertes et incidents, avec un cas de corrélation supplémentaire R13 : l'événement de gestion Azure est daté quelques secondes après la fin du script, et son heure correspond exactement à la plage source de l'alerte. Cet exemple souligne la différence entre l'horloge du client qui exécute une commande et le fournisseur qui émet le journal. Les résultats réels détaillés et les limites apparaissent dans `results/detection-summary.md`, séparément de cet état de l'art.

## 6. Architecture de référence et limites d'une réponse automatisée

Une architecture SOC cloud à cinq couches distingue les ressources qui émettent les événements, la collecte/centralisation, l'analyse/détection, la visualisation/investigation et la réponse. Cette séparation facilite la maintenance des règles sans modifier les workloads. Les composants sont complémentaires : les NSG empêchent certains flux, l'agent transmet des journaux, le workspace conserve les données, Sentinel émet des alertes et le Workbook présente les informations utiles à la qualification. La réponse utilise ensuite les incidents comme point de départ et doit obtenir des permissions strictement limitées à l'action nécessaire.

Les identités managées évitent de distribuer des secrets d'accès statiques à chaque application. Le moindre privilège implique néanmoins de définir précisément le rôle, le scope de l'attribution et le besoin fonctionnel. Pour un playbook de réponse, un rôle général sur l'abonnement serait excessif ; il faut préférer un scope restreint et, si nécessaire, un rôle personnalisé. La séparation des identités entre playbooks limite les effets d'une mauvaise configuration. Les journaux d'exploitation doivent pouvoir montrer quelle action a été demandée, autorisée, réalisée et annulée ou restaurée.

Le choix Azure Logic Apps pour les playbooks vise des workflows cloud gérés et des historiques d'exécution, sans déployer un nouveau serveur de réponse. Dans l'état initial de réalisation, le déclenchement est prévu manuellement par l'analyste sur un incident réel. Les actions doivent notifier et créer une tâche d'investigation ; le confinement prévu consiste à refuser temporairement un seul flux de test entre deux VM, puis restaurer l'état réseau. Il ne s'agit pas d'une isolation totale d'un hôte. La connexion Office 365 Outlook nécessite l'autorisation du titulaire du compte, et la remise d'un email n'est prouvée qu'après un test effectif. L'intégration automatique native du déclenchement et les actions supplémentaires restent des extensions à vérifier.

Les contraintes économiques orientent l'architecture. Les services cloud gérés permettent de ne pas réserver un serveur SIEM ou SOAR complet, mais peuvent introduire des coûts d'ingestion, de stockage, de calcul et d'exécution. Le crédit d'un abonnement étudiant est limité. Une estimation préalable, un suivi du budget et une désactivation des ressources inutilisées réduisent les risques sans pour autant garantir un plafond technique de dépense. Le choix d'un cluster K3s mono-noeud et d'une DB locale est adapté à un laboratoire limité en ressources ; il faut expliciter l'absence de haute disponibilité et de garantie de production.

En conclusion, la qualité d'un SOC ne se résume pas au nombre de produits déployés. Elle dépend de la pertinence des sources, des droits minimaux, de la validation des détections, de la capacité d'investigation, de la réponse contrôlée et de la documentation des limites. Le projet SOC Cloud G3 applique cette démarche à un périmètre Azure autorisé. Le résultat doit être évalué sur des preuves techniques et sur l'ensemble du cahier des charges, même lorsque certaines fonctionnalités restent incomplètes sous la contrainte de temps.

## Références

1. Microsoft Learn, *Shared responsibility in the cloud*, https://learn.microsoft.com/en-us/azure/security/fundamentals/shared-responsibility
2. Cloud Security Alliance, *Top Threats to Cloud Computing 2024*, août 2024, https://cloudsecurityalliance.org/artifacts/top-threats-to-cloud-computing-2024
3. OWASP Foundation, *OWASP Top 10*, https://owasp.org/projects/Top-ten
4. OWASP Foundation, *OWASP Kubernetes Top Ten*, https://kubernetes-top10.owasp.org/
5. Microsoft Learn, *Microsoft Defender for Cloud Overview*, https://learn.microsoft.com/en-us/azure/defender-for-cloud/defender-for-cloud-introduction
6. Microsoft Learn, *What is Microsoft Sentinel SIEM?*, https://learn.microsoft.com/en-us/azure/sentinel/overview
7. MITRE ATT&CK, *Enterprise Matrix — IaaS*, https://attack.mitre.org/matrices/enterprise/cloud/azure/
8. Microsoft Learn, *Authenticate playbooks to Microsoft Sentinel*, https://learn.microsoft.com/en-us/azure/sentinel/automation/authenticate-playbooks-to-sentinel

Références web consultées le 23/12/2026. Le document de référence pédagogique est l'énoncé officiel du PFA G3, Pr. Hatim Jaadouni, sections 2–6 ; il est conservé localement hors dépôt public.
