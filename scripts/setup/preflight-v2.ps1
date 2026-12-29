# SOC Cloud G3 V2 - inventory only. No cloud mutations or secrets printed.
# Run in Windows PowerShell 5.1 from project root.
$ErrorActionPreference = 'Stop'
$rg = 'rg-soc-cloud-g3'
$project = (Resolve-Path (Join-Path $PSScriptRoot '../..')).Path
$statePath = Join-Path $project 'infrastructure/terraform/terraform.tfstate'

function Invoke-AzRead {
    param([string]$Title, [string[]]$AzArgs)
    Write-Host "`n--- $Title ---"
    & az @AzArgs
    if ($LASTEXITCODE -ne 0) {
        throw "Azure CLI failed for '$Title'. Stop here; do not change resources."
    }
}
if (-not (Get-Command az -ErrorAction SilentlyContinue)) {
    throw 'Azure CLI is missing. Install and verify it before continuing.'
}
if (-not (Test-Path -LiteralPath $statePath)) {
    throw 'Existing Terraform state is missing. STOP; recover state before proceeding.'
}
$state = Get-Content -LiteralPath $statePath -Raw -Encoding UTF8 | ConvertFrom-Json
$rgResource = @($state.resources | Where-Object {
    $_.type -eq 'azurerm_resource_group' -and $_.mode -eq 'managed'
} | ForEach-Object {$_.instances} | Where-Object {$_.attributes.name -eq $rg})
if ($rgResource.Count -ne 1) { throw 'Cannot uniquely identify existing lab resource group in state.' }
$expectedId = ([string]$rgResource[0].attributes.id -split '/')[2]
if ($expectedId -notmatch '^[0-9a-fA-F-]{36}$') { throw 'Invalid subscription identity in state.' }
$accountRaw = & az account show --query '{id:id,name:name,state:state}' -o json --only-show-errors
if ($LASTEXITCODE -ne 0) { throw 'Azure authentication check failed. Sign in using az login if needed.' }
$account = $accountRaw | ConvertFrom-Json
if ($account.id -ne $expectedId) { throw 'Active subscription is not the one in V1 state. STOP; select the correct Azure for Students subscription.' }
if ($account.state -ne 'Enabled') { throw 'Subscription is not Enabled. STOP; check Azure Portal.' }
Write-Host "Subscription matches V1 state: $($account.name) | $($account.state)"
Write-Host 'No subscription ID or account email printed.'
Invoke-AzRead 'Lab resource group' @('group','show','-n',$rg,'--query','{Name:name,Location:location,State:properties.provisioningState}','-o','table','--only-show-errors')
Invoke-AzRead 'Resource inventory' @('resource','list','-g',$rg,'--query','[].{Name:name,Type:type,Location:location}','-o','table','--only-show-errors')
Invoke-AzRead 'VM configuration' @('vm','list','-g',$rg,'--query','[].{Name:name,Size:hardwareProfile.vmSize,State:provisioningState,Location:location}','-o','table','--only-show-errors')
foreach ($vm in @('vm-app-soc-cloud-g3','vm-test-soc-cloud-g3')) {
    Invoke-AzRead "Power state: $vm" @('vm','get-instance-view','-g',$rg,'-n',$vm,'--query',"instanceView.statuses[?starts_with(code, 'PowerState/')].displayStatus | [0]",'-o','tsv','--only-show-errors')
}
Invoke-AzRead 'Managed disks' @('disk','list','-g',$rg,'--query','[].{Name:name,SizeGB:diskSizeGb,State:diskState,Provisioning:provisioningState}','-o','table','--only-show-errors')
Invoke-AzRead 'Snapshots' @('snapshot','list','-g',$rg,'--query','[].{Name:name,State:provisioningState,Incremental:incremental}','-o','table','--only-show-errors')
Invoke-AzRead 'Static public IP inventory (addresses hidden)' @('network','public-ip','list','-g',$rg,'--query','[].{Name:name,SKU:sku.name,Allocation:publicIPAllocationMethod,State:provisioningState}','-o','table','--only-show-errors')
Invoke-AzRead 'Log Analytics configuration' @('monitor','log-analytics','workspace','list','-g',$rg,'--query','[].{Name:name,RetentionDays:retentionInDays,DailyCapGB:workspaceCapping.dailyQuotaGb,State:provisioningState}','-o','table','--only-show-errors')
Invoke-AzRead 'Storage security settings' @('storage','account','list','-g',$rg,'--query','[].{Name:name,HTTPS:enableHttpsTrafficOnly,PublicBlob:allowBlobPublicAccess,SharedKey:allowSharedKeyAccess,DefaultNetwork:networkRuleSet.defaultAction}','-o','table','--only-show-errors')
Write-Host "`n--- Terraform state inventory (local) ---"
$state.resources | Where-Object {$_.mode -eq 'managed'} | Group-Object type | ForEach-Object { [pscustomobject]@{Type=$_.Name;Instances=(@($_.Group | ForEach-Object {$_.instances})).Count} } | Format-Table -AutoSize
Write-Host "`nRead-only preflight complete. No Azure resources were deployed, started, stopped, or modified."
Write-Host 'Still verify credit, annual expiration, actual charges and Sentinel/Defender trial status in Azure Portal.'
Write-Host 'Snapshots alone do not prove that PostgreSQL can be restored. Do not delete/resize anything.'
