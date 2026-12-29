# J2 checks only. No registration, resource creation, network rule or file change.
$ErrorActionPreference = 'Stop'
$root = (Resolve-Path (Join-Path $PSScriptRoot '../..')).Path
$rg = 'rg-soc-cloud-g3'
$region = 'italynorth'
$state = Get-Content -LiteralPath (Join-Path $root 'infrastructure/terraform/terraform.tfstate') -Raw -Encoding UTF8 | ConvertFrom-Json
$rgState = @($state.resources | Where-Object {$_.mode -eq 'managed' -and $_.type -eq 'azurerm_resource_group'} | ForEach-Object {$_.instances} | Where-Object {$_.attributes.name -eq $rg})
if ($rgState.Count -ne 1) {throw 'Cannot identify lab resource group.'}
$sub = ([string]$rgState[0].attributes.id -split '/')[2]
$active = & az account show --query id -o tsv --only-show-errors
if ($LASTEXITCODE -ne 0 -or ([string]$active).Trim() -ne $sub) {throw 'Wrong or unavailable Azure subscription.'}
Write-Host 'Verified existing lab subscription.'
Write-Host "`n--- Providers (no registrations made) ---"
foreach ($provider in @('Microsoft.KeyVault','Microsoft.ManagedIdentity','Microsoft.Network','Microsoft.Insights')) {
    $raw = & az provider show -n $provider --query registrationState -o tsv --only-show-errors
    if ($LASTEXITCODE -ne 0) {Write-Warning "Cannot inspect $provider"} else {Write-Host "$provider : $raw"}
}
Write-Host "`n--- Existing VNet service endpoints ---"
& az network vnet subnet list -g $rg --vnet-name vnet-soc-cloud-g3 --query '[].{Name:name,Endpoints:serviceEndpoints[].service}' -o json --only-show-errors
if ($LASTEXITCODE -ne 0) {throw 'Subnet inventory failed.'}
Write-Host "`n--- Existing Bastion hosts (no creation) ---"
& az resource list -g $rg --resource-type Microsoft.Network/bastionHosts --query '[].{Name:name,Location:location}' -o json --only-show-errors
if ($LASTEXITCODE -ne 0) {Write-Warning 'Bastion inventory unavailable.'}
Write-Host 'Developer SKU is documented as free in Italy North; actual deployment eligibility requires subscription validation.'
Write-Host "`n--- VM power state ---"
foreach ($vm in @('vm-app-soc-cloud-g3','vm-test-soc-cloud-g3')) {
    $power = & az vm get-instance-view -g $rg -n $vm --query "instanceView.statuses[?starts_with(code,'PowerState/')].displayStatus | [0]" -o tsv --only-show-errors
    if ($LASTEXITCODE -ne 0) {Write-Warning "Cannot query $vm"} else {Write-Host "${vm}: $power"}
}
Write-Host "`n--- Key Vault Standard retail price candidates (USD) ---"
try {
    $filter = [uri]::EscapeDataString("armRegionName eq '$region' and serviceName eq 'Key Vault' and priceType eq 'Consumption'")
    $url = 'https://prices.azure.com/api/retail/prices?currencyCode=USD&$filter=' + $filter
    $items = @()
    for ($i=0; $url -and $i -lt 10; $i++) {
        $page = Invoke-RestMethod -Uri $url -TimeoutSec 25
        $items += @($page.Items)
        $url = $page.NextPageLink
        if ($url -and ([uri]$url).Host -ne 'prices.azure.com') {throw 'Unexpected catalogue pagination host.'}
    }
    $standard = @($items | Where-Object {($_.productName + ' ' + $_.skuName + ' ' + $_.meterName) -match 'Standard|Vault Operations|Secret' -and ($_.productName + ' ' + $_.skuName + ' ' + $_.meterName) -notmatch 'Premium|HSM|Managed HSM|Protected Key|Certificate' -and $_.unitOfMeasure -match '10K|10,000|10000'})
    if ($standard.Count) {
        $standard | Select-Object productName,meterName,unitOfMeasure,retailPrice | Sort-Object productName,meterName -Unique | Format-Table -AutoSize
    } else {Write-Warning 'No unambiguous Standard operations meter found. Verify Azure Pricing Calculator manually.'}
} catch {Write-Warning 'Retail catalogue unavailable. Verify the Key Vault calculator before deployment.'}
Write-Host 'Key Vault transactions and audit ingestion are usage-based; not an unlimited free service.'
Write-Host 'Check remaining credit, budget alerts and trial status in portal before applying a plan.'
Write-Host 'Read-only preflight complete. No resources changed.'
