param(
    [ValidatePattern('^[a-z0-9]+$')]
    [string]$Region = 'westeurope'
)

# Contrôles strictement en lecture seule. Ne crée, ne modifie ni ne supprime de ressource Azure.
$ErrorActionPreference = 'Stop'

function Invoke-AzureRead {
    param([string[]]$Arguments)
    & az @Arguments --only-show-errors
    if ($LASTEXITCODE -ne 0) {
        Write-Warning 'Cette vérification a échoué : contrôler droits, abonnement ou réseau.'
    }
}

if (-not (Get-Command az -ErrorAction SilentlyContinue)) {
    throw 'Azure CLI absent du PATH. Installer Microsoft.AzureCLI, puis rouvrir PowerShell.'
}

Write-Host '--- Versions ---'
& az version
if (Get-Command terraform -ErrorAction SilentlyContinue) {
    & terraform version
} else {
    Write-Warning 'Terraform absent du PATH.'
}

Write-Host '--- Abonnement actif (sans identifiant ni adresse email) ---'
$account = & az account show --query '{name:name,state:state,isDefault:isDefault}' -o json --only-show-errors
if ($LASTEXITCODE -ne 0) {
    throw 'Authentification absente ou inaccessible. Exécuter az login dans une session interactive, puis sélectionner Azure for Students.'
}
$accountInfo = $account | ConvertFrom-Json
$accountInfo | Format-List
if ($accountInfo.state -ne 'Enabled' -or $accountInfo.name -notmatch 'Student') {
    Write-Warning 'Abonnement actif non identifié comme Azure for Students ou non actif. Vérifier manuellement avant tout déploiement.'
}

Write-Host "--- Région candidate : $Region ---"
Invoke-AzureRead -Arguments @('account','list-locations','--query',"[?name=='$Region'].{Name:name,DisplayName:displayName}",'-o','table')
Write-Host '--- Quotas de calcul régionaux ---'
Invoke-AzureRead -Arguments @('vm','list-usage','--location',$Region,'-o','table')

Write-Host '--- SKU candidats et éventuelles restrictions ---'
Invoke-AzureRead -Arguments @('vm','list-skus','--location',$Region,'--resource-type','virtualMachines','--all','--query',"[?name=='Standard_B2ms' || name=='Standard_B2s'].{Name:name,Restrictions:restrictions}",'-o','json')

Write-Host '--- État des fournisseurs de ressources (aucun enregistrement effectué) ---'
$providers = @('Microsoft.Compute','Microsoft.Network','Microsoft.Storage','Microsoft.Insights','Microsoft.OperationalInsights','Microsoft.SecurityInsights','Microsoft.Logic','Microsoft.ManagedIdentity','Microsoft.KeyVault')
foreach ($provider in $providers) {
    Invoke-AzureRead -Arguments @('provider','show','--namespace',$provider,'--query','{Provider:namespace,State:registrationState}','-o','table')
}

Write-Host '--- À vérifier manuellement dans le portail ---'
Write-Host 'Crédit restant et date expiration ; rôle au niveau abonnement et droits Entra ; prix régionaux ; capacité à définir les budgets ; éligibilité essai Sentinel.'
Write-Host 'Aucune ressource Azure déployée par ce script.'
