# Reproduction du laboratoire

## Prérequis et limites

Windows PowerShell 5.1 ou PowerShell compatible, Azure CLI authentifiée avec son propre compte, Terraform >= 1.6 et < 2.0, abonnement de laboratoire autorisé, outils Linux et accès aux sources nécessaires. Les scripts ont été conçus pour le nom `soc-cloud-g3`, la région historique Italy North et les adresses privées du schéma. Ne pas les lancer sur des ressources tierces. Les options V2 sont désactivées par défaut. Les coûts et quotas doivent être revérifiés.

## Configuration locale

1. Créer un clone local et vérifier que l'abonnement sélectionné est bien le sien. Exécuter `scripts/setup/check-azure.ps1`, `scripts/setup/find-azure-region.ps1` et les scripts de devis avant tout déploiement.
2. Utiliser `scripts/setup/prepare-ssh.ps1` et `scripts/setup/prepare-terraform.ps1` après lecture des paramètres : les clés et la configuration sont locales. Le fichier `infrastructure/terraform/terraform.tfvars.example` est un exemple non opérationnel ; préparer son propre `terraform.tfvars.json` ignoré par Git selon les scripts. Ne jamais recopier les états ou plans d'un autre abonnement.
3. Plusieurs scripts V2 historiques comparent les noms globaux exacts. Le suffixe `00000000` est un marqueur de publication. Dans un clone de travail uniquement, remplacer ce suffixe par les huit premiers caractères hexadécimaux du SHA-256 de l'identifiant de **son propre** abonnement, après contrôle du nom retourné par Terraform. Ne pas commiter ce remplacement.

```powershell
# À la racine du clone de travail, après az login et vérification du compte
$sub = (az account show --query id -o tsv).Trim()
if ($sub -notmatch '^[a-fA-F0-9-]{36}$') { throw 'Abonnement invalide' }
$sha = [Security.Cryptography.SHA256]::Create()
try { $suffix = -join ($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($sub)) | ForEach-Object { $_.ToString('x2') }); $suffix = $suffix.Substring(0,8) } finally { $sha.Dispose() }
# Ne remplacer que dans les scripts PowerShell copiés contenant le marqueur.
Get-ChildItem ./scripts -Recurse -File -Filter *.ps1 | ForEach-Object {
  $s = [IO.File]::ReadAllText($_.FullName)
  if ($s.Contains('00000000')) { [IO.File]::WriteAllText($_.FullName, $s.Replace('00000000',$suffix), [Text.UTF8Encoding]::new($false)) }
}
$env:ARM_SUBSCRIPTION_ID = $sub
```

Vérifier manuellement les noms, région, IP et contrôles d'abonnement dans chaque script avant exécution ; le marqueur n'est pas une garantie de portabilité universelle. Les scripts sont fournis comme code historique reproductible à adapter, non comme déploiement automatisé validé dans un abonnement neuf.

## Déploiement progressif V1

- [Terraform README](../infrastructure/terraform/README.md) : fournisseurs, réseau, stockage, compute, workspace, Sentinel. `terraform init`, `terraform validate`, puis `terraform plan -out tfplan`. Lire le plan complet, vérifier budget et périmètre avant d'exécuter `terraform apply tfplan` ; ne pas appliquer automatiquement.
- `scripts/linux/install-k3s.sh`, `scripts/setup/prepare-app-run-command.ps1`, `scripts/linux/deploy-app.sh`, `scripts/linux/install-log-forwarder.sh` : K3s et application privée. Adapter et suivre les instructions des scripts ; ne jamais publier l'application de laboratoire sur Internet.
- Vérification : `scripts/validation/verify-infrastructure.ps1`, `scripts/linux/verify-network-test.sh`, `scripts/linux/verify-app-functional.sh`, `scripts/validation/query-first-logs.ps1`, `scripts/validation/query-workload-logs.ps1`. Les tests réseau et d'application sont exécutés sur les VM indiquées dans l'architecture.
- [Catalogue Sentinel](../detections/README.md) : vérifier les requêtes, activer les seuls IDs approuvés, observer la télémétrie et les incidents. [Workbook](../dashboard/README.md) et [SOAR](../soar/README.md) : approbations distinctes et compte Outlook personnel autorisé, jamais de secret partagé.

## Ajouts V2 et ordre de validation

| Étape | Scripts principaux | Validation attendue |
|---|---|---|
| Sauvegarde | backup-postgres-v2.sh, export-postgres-backup-runcommand.ps1 | Restauration temporaire et intégrité |
| IAM et ABAC | preflight-iam-v2.ps1, verify-abac-v2.sh | Accès et refus attendus |
| Key Vault, Bastion | preflight-j2.ps1, verify-keyvault-v2.sh, prepare-bastion-v2.ps1 | Rotation et audit, connexion à valider |
| CSPM / policy | preflight-j3.ps1, query-policy-v2.ps1, query-posture-v2.ps1 | Audit conforme et état posture |
| Réseau | preflight-j4.ps1, prepare-flow-v2.ps1, query-flow-v2.ps1 | Réception des blobs, contenu encore à vérifier |
| Linux Auditd | install-auditd-v2.sh, test-auditd-v2.sh, query-auditd-v2.ps1, prepare-audit-detections-v2.ps1 | Événements et incidents |
| Détection Cloud | prepare-cloud-detections-v2.ps1 | KQL valide et incidents distincts |
| SOAR | prepare-soar-diagnostics-v2.ps1, query-soar-diagnostics-v2.ps1 | Diagnostic et exécution réelle |
| Windows | prepare-windows-v2.ps1, install-sysmon-v2.ps1, test-windows-v2.ps1, query-windows-v2.ps1 | AMA, 4625, Sysmon ID 1, R25/R26 |
| Intelligence | test-ti-v2.sh, query-ti-v2.ps1, prepare-ti-rule-v2.ps1 | IOC synthétique, corrélation et incident ; non validé historiquement |

Les fichiers `.ps1` sont exécutés depuis le poste d'administration ; les `.sh` et scripts Windows distants sont exécutés sur la VM appropriée (Azure Run Command ou accès autorisé). Les scripts de préparation peuvent générer des plans : une validation de syntaxe n'est pas une autorisation de les appliquer. Les options approuvées sont persistées localement par `set-approved-options.ps1`. Les métriques historiques et les captures ne garantissent pas l'état du nouveau déploiement.

## Coûts et arrêt

Suivre Cost Management. Ne pas activer les plans payants Defender ou Traffic Analytics sans accord. Désactiver Traffic Analytics en fin d'essai, vérifier son état, conserver Flow Logs si nécessaire. Désallouer les VM inutilisées ; disques, IP et services annexes peuvent continuer à coûter. Avant toute suppression, sauvegarder les données et vérifier le périmètre.
