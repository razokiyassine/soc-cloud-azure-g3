param([switch]$DeployApprovedAnalytics,[switch]$PreviewDisable,[switch]$DisableApprovedAnalytics)
# Default is preview; explicit switches for limited activation or disabling.
if($DeployApprovedAnalytics -and ($PreviewDisable -or $DisableApprovedAnalytics)){throw 'Choose one action.'}
$disable=$PreviewDisable -or $DisableApprovedAnalytics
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
$vnet="$rgId/providers/Microsoft.Network/virtualNetworks/vnet-soc-cloud-g3"
$expected="/subscriptions/$sub/resourceGroups/NetworkWatcherRG/providers/Microsoft.Network/networkWatchers/NetworkWatcher_italynorth/flowLogs/fl-vnet-soc-cloud-g3-v2"
$law=Read-AzJson @('monitor','log-analytics','workspace','show','-g',$rg.name,'-n','law-soc-cloud-g3-00000000')
if($law.location -ne 'italynorth' -or $law.provisioningState -ne 'Succeeded' -or $law.id -ne "$rgId/providers/Microsoft.OperationalInsights/workspaces/law-soc-cloud-g3-00000000" -or $law.customerId -notmatch '^[a-f0-9-]{36}$'){throw 'Expected lab workspace unavailable.'}
function Confirm-Base($obj){
    $p=$obj.properties
    $ids=@($obj.identity.userAssignedIdentities.PSObject.Properties.Name)
    if($obj.identity.type -ne 'UserAssigned' -or $ids.Count -ne 1 -or $ids[0] -ne $mi.id -or $p.enabled -ne $true -or $p.targetResourceId -ne $vnet -or $p.storageId -ne $st.id -or $p.retentionPolicy.enabled -ne $true -or $p.retentionPolicy.days -ne 3 -or $p.format.type -ne 'JSON' -or $p.format.version -ne 2){throw 'Flow log base settings differ; stop.'}
}
$current=Read-AzJson @('rest','--method','get','--url',"https://management.azure.com${expected}?api-version=2024-05-01")
Confirm-Base $current
if($current.properties.provisioningState -ne 'Succeeded' -or $current.properties.flowAnalyticsConfiguration.networkWatcherFlowAnalyticsConfiguration.enabled -ne [bool]$disable){throw 'Unexpected current TA state; stop.'}
$template=Join-Path $root 'infrastructure/arm/flow-log-v2-analytics.json'
$argsCommon=@('--resource-group','NetworkWatcherRG','--name','soc-g3-v2-traffic-analytics','--mode','Incremental','--template-file',$template,'--parameters',"vnetId=$vnet","storageId=$($st.id)","identityId=$($mi.id)","workspaceId=$($law.customerId)","workspaceResourceId=$($law.id)")
if($disable){
    $template=Join-Path $root 'infrastructure/arm/flow-log-v2.json'
    $argsCommon=@('--resource-group','NetworkWatcherRG','--name','soc-g3-v2-traffic-analytics-disable','--mode','Incremental','--template-file',$template,'--parameters',"vnetId=$vnet","storageId=$($st.id)","identityId=$($mi.id)")
    Write-Host 'Preview: disable Traffic Analytics only; keep existing flow log enabled.'
}else{Write-Host 'Preview: existing flow log + existing workspace, 60-minute processing; no deployment yet.'}
$preview=Read-AzJson (@('deployment','group','what-if')+$argsCommon+@('--no-pretty-print','--result-format','FullResourcePayloads'))
if($preview.status -and $preview.status -ne 'Succeeded'){throw 'What-If did not succeed.'}
$changes=@($preview.changes|Where-Object {$_})
if(-not $changes.Count){$changes=@($preview.properties.changes|Where-Object {$_})}
$actions=@($changes|Where-Object {$_.changeType -notin @('Ignore','NoChange')})
foreach($a in $actions){Write-Host "$($a.changeType) $(($a.resourceId -split '/')[-1])";foreach($delta in @($a.delta|Where-Object {$_})){Write-Host "What-If changed path: $($delta.path)"}}
if($actions.Count -ne 1 -or $actions[0].changeType -ne 'Modify' -or $actions[0].resourceId -ne $expected){throw 'Unexpected What-If actions. Stop.'}
$delta=@($actions[0].delta|Where-Object {$_})
if(-not $delta.Count -or @($delta|Where-Object {$_.path -notmatch '^properties\.flowAnalyticsConfiguration(?:\.|\[|$)'}).Count){throw 'Non-analytics or unknown change paths; review manually.'}
Confirm-Base $actions[0].after
function Confirm-Analytics($obj){
    Confirm-Base $obj
    $ta=$obj.properties.flowAnalyticsConfiguration.networkWatcherFlowAnalyticsConfiguration
    if($disable){
        if($ta.enabled -ne $false){throw 'Expected disabled analytics.'}
    }elseif($ta.enabled -ne $true -or $ta.trafficAnalyticsInterval -ne 60 -or $ta.workspaceId -ne $law.customerId -or $ta.workspaceResourceId -ne $law.id -or $ta.workspaceRegion -ne 'italynorth'){throw 'Unexpected analytics settings.'}
}
Confirm-Analytics $actions[0].after
if($disable){Write-Host 'Preview verified: 1 Modify (analytics only), disable; flow logging remains ON.'}
else{
    Write-Host 'Preview verified: 1 Modify (analytics only), 60 min, existing lab workspace; 0 Create/Delete in template.'
    Write-Host 'Azure service may create managed NWTA DCR/DCE resources on actual activation (not part of this template).'
}
if(-not($DeployApprovedAnalytics -or $DisableApprovedAnalytics)){Write-Host 'Preview only. No deployment, analytics activation, permission or storage settings changed.';return}
Write-Host 'Approved change requested; applying the verified incremental template.'
$result=Read-AzJson (@('deployment','group','create')+$argsCommon)
if($result.properties.provisioningState -ne 'Succeeded'){throw 'Deployment not confirmed; inspect actual resources.'}
$live=Read-AzJson @('rest','--method','get','--url',"https://management.azure.com${expected}?api-version=2024-05-01")
Confirm-Analytics $live
if($live.properties.provisioningState -ne 'Succeeded'){throw 'Live provisioning not confirmed.'}
if($disable){Write-Host 'Traffic Analytics disabled and live configuration verified. Flow logs remain active.'}
else{
    Write-Host 'Traffic Analytics activated; live configuration verified. Data ingestion is not yet validated.'
    Write-Host 'Review costs and disable after the approved 24h trial. No automatic shutdown or spending cap is configured.'
    Write-Host 'Disable preview: .\scripts\setup\prepare-traffic-analytics-v2.ps1 -PreviewDisable'
    Write-Host 'Approved disable: .\scripts\setup\prepare-traffic-analytics-v2.ps1 -DisableApprovedAnalytics'
}