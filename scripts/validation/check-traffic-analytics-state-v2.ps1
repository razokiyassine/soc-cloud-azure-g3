# Read-only recovery check after ARM deployment timeout.
$ErrorActionPreference='Stop'
$root=(Resolve-Path (Join-Path $PSScriptRoot '../..')).Path
$state=[IO.File]::ReadAllText((Join-Path $root 'infrastructure/terraform/terraform.tfstate'))|ConvertFrom-Json
function State-Resource([string]$Type,[string]$Name){
    $items=@($state.resources|Where-Object {$_.mode -eq 'managed' -and $_.type -eq $Type -and $_.name -eq $Name -and -not $_.module}|ForEach-Object {$_.instances})
    if($items.Count -ne 1){throw "Missing unique $Type.$Name in state."}
    $items[0].attributes
}
function Read-AzJson([string[]]$Arguments){
    $raw=& az @Arguments --only-show-errors -o json
    if($LASTEXITCODE -ne 0 -or -not $raw){throw "Azure read failed: $($Arguments[0]) $($Arguments[1])"}
    ConvertFrom-Json -InputObject ($raw -join "`n")
}
$rg=State-Resource 'azurerm_resource_group' 'lab'
$st=State-Resource 'azurerm_storage_account' 'flow_v2'
$mi=State-Resource 'azurerm_user_assigned_identity' 'flow_v2'
$rgId=[string]$rg.id
$sub=($rgId -split '/')[2]
$active=& az account show --query id -o tsv --only-show-errors
if($LASTEXITCODE -ne 0 -or $active -ne $sub -or $rg.name -ne 'rg-soc-cloud-g3'){throw 'Wrong subscription or group.'}
$deploymentState='Unknown'
try{
    $d=Read-AzJson @('deployment','group','show','-g','NetworkWatcherRG','-n','soc-g3-v2-traffic-analytics-disable','--query','{State:properties.provisioningState,Timestamp:properties.timestamp,ErrorCode:properties.error.code}')
    $deploymentState=[string]$d.State
    $d|Format-List
}catch{Write-Warning 'Disable deployment status unavailable; no retry authorized.'}
$id="/subscriptions/$sub/resourceGroups/NetworkWatcherRG/providers/Microsoft.Network/networkWatchers/NetworkWatcher_italynorth/flowLogs/fl-vnet-soc-cloud-g3-v2"
$live=Read-AzJson @('rest','--method','get','--url',"https://management.azure.com${id}?api-version=2024-05-01")
$p=$live.properties
$ta=$p.flowAnalyticsConfiguration.networkWatcherFlowAnalyticsConfiguration.enabled
$taLabel='Unknown'
if($ta -is [bool]){$taLabel=[string]$ta}
$ids=@($live.identity.userAssignedIdentities.PSObject.Properties.Name)
$baseOK=($p.enabled -eq $true -and $p.targetResourceId -eq "$rgId/providers/Microsoft.Network/virtualNetworks/vnet-soc-cloud-g3" -and $p.storageId -eq $st.id -and $live.identity.type -eq 'UserAssigned' -and $ids.Count -eq 1 -and $ids[0] -eq $mi.id -and $p.retentionPolicy.enabled -eq $true -and $p.retentionPolicy.days -eq 3 -and $p.format.type -eq 'JSON' -and $p.format.version -eq 2)
[pscustomobject]@{
    FlowLog='fl-vnet-soc-cloud-g3-v2'
    ProvisioningState=$p.provisioningState
    FlowLogging=$p.enabled
    TrafficAnalytics=$taLabel
    RetentionDays=$p.retentionPolicy.days
    BaseConfigurationPreserved=$baseOK
}|Format-List
if(-not $baseOK){Write-Warning 'Base settings differ. Stop; investigate before changes.'}
elseif($p.provisioningState -ne 'Succeeded' -or $deploymentState -notin @('Succeeded','Failed','Canceled')){
    Write-Warning 'Operation not confirmed terminal. Wait and rerun this read-only check; do not retry deployment.'
}
elseif($taLabel -eq 'False'){
    Write-Host 'PASS: Traffic Analytics OFF, flow logging ON, base configuration preserved.'
}
elseif($taLabel -eq 'True' -and $deploymentState -in @('Failed','Canceled')){
    Write-Warning 'Analytics still ON; disable deployment ended unsuccessfully. Review a fresh -PreviewDisable before any approved retry.'
}else{Write-Warning 'Unexpected or uncertain state. Investigate; do not retry blindly.'}
Write-Host 'Read-only check complete. No Azure resources modified.'
