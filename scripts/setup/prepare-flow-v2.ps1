param([switch]$DeployApprovedFlow)
# Fresh What-If required before explicit approved creation. Never changes VNet/NSGs.
$ErrorActionPreference='Stop'
$root=(Resolve-Path (Join-Path $PSScriptRoot '../..')).Path
$state=[IO.File]::ReadAllText((Join-Path $root 'infrastructure/terraform/terraform.tfstate'))|ConvertFrom-Json
function Get-StateAttributes {
    param([string]$Type,[string]$Name)
    $items=@($state.resources|Where-Object {$_.mode -eq 'managed' -and $_.type -eq $Type -and $_.name -eq $Name -and -not $_.module}|ForEach-Object {$_.instances})
    if($items.Count -ne 1){throw "Expected exactly one applied Terraform resource: $Type.$Name."}
    $items[0].attributes
}
function Get-AzJson {
    param([string[]]$Arguments)
    $raw=& az @Arguments --only-show-errors -o json
    if($LASTEXITCODE -ne 0 -or -not $raw){throw "Azure operation failed: $($Arguments[0]) $($Arguments[1])."}
    ConvertFrom-Json -InputObject ($raw -join "`n")
}
$rg=Get-StateAttributes 'azurerm_resource_group' 'lab'
$rgId=[string]$rg.id
$sub=($rgId -split '/')[2]
$active=& az account show --query id -o tsv --only-show-errors
if($LASTEXITCODE -ne 0 -or $active -ne $sub -or $rg.name -ne 'rg-soc-cloud-g3'){throw 'Unexpected lab scope.'}
$st=Get-StateAttributes 'azurerm_storage_account' 'flow_v2'
$mi=Get-StateAttributes 'azurerm_user_assigned_identity' 'flow_v2'
$role=Get-StateAttributes 'azurerm_role_assignment' 'flow_v2'
$vnet="$rgId/providers/Microsoft.Network/virtualNetworks/vnet-soc-cloud-g3"
$watcher="/subscriptions/$sub/resourceGroups/NetworkWatcherRG/providers/Microsoft.Network/networkWatchers/NetworkWatcher_italynorth"
$expected="$watcher/flowLogs/fl-vnet-soc-cloud-g3-v2"
if($st.name -notmatch '^stflowg3v2[a-f0-9]{8}$' -or $st.id -ne "$rgId/providers/Microsoft.Storage/storageAccounts/$($st.name)" -or $mi.id -ne "$rgId/providers/Microsoft.ManagedIdentity/userAssignedIdentities/id-soc-cloud-g3-flow-v2" -or $role.scope -ne $st.id -or $role.principal_id -ne $mi.principal_id){throw 'Unexpected flow log dependencies in state.'}
$s=Get-AzJson @('storage','account','show','-g',$rg.name,'-n',$st.name)
if($s.location -ne 'italynorth' -or $s.sku.name -ne 'Standard_LRS' -or $s.kind -ne 'StorageV2' -or $s.enableHttpsTrafficOnly -ne $true -or $s.allowBlobPublicAccess -ne $false -or $s.allowSharedKeyAccess -ne $false -or $s.minimumTlsVersion -ne 'TLS1_2' -or $s.networkRuleSet.defaultAction -ne 'Deny' -or $s.networkRuleSet.bypass -ne 'AzureServices' -or @($s.networkRuleSet.ipRules|Where-Object {$_}).Count -or @($s.networkRuleSet.virtualNetworkRules|Where-Object {$_}).Count){throw 'Dedicated storage security configuration not verified.'}
$identity=Get-AzJson @('identity','show','-g',$rg.name,'-n',$mi.name)
if($identity.principalId -ne $mi.principal_id){throw 'Identity mismatch.'}
$r=Get-AzJson @('rest','--method','get','--url',"https://management.azure.com$($role.id)?api-version=2022-04-01")
if($r.properties.scope -ne $st.id -or $r.properties.principalId -ne $mi.principal_id -or $r.properties.roleDefinitionId -notmatch '/ba92f5b4-2d11-453d-a403-e96b0029c9fe$'){throw 'Live storage writer role not verified.'}
$v=Get-AzJson @('resource','show','--ids',$vnet,'--api-version','2024-05-01')
$w=Get-AzJson @('resource','show','--ids',$watcher,'--api-version','2024-05-01')
if($v.location -ne 'italynorth' -or $w.location -ne 'italynorth' -or $w.properties.provisioningState -ne 'Succeeded'){throw 'Existing VNet or watcher unavailable.'}
$page=Get-AzJson @('rest','--method','get','--url',"https://management.azure.com${watcher}/flowLogs?api-version=2024-05-01")
if($page.nextLink){throw 'Regional flow log inventory pagination needs review.'}
if(@($page.value|Where-Object {$_ -and ($_.id -eq $expected -or $_.properties.targetResourceId -eq $vnet -or $_.properties.targetResourceId -like "$vnet/*")}).Count){throw 'Existing lab flow log found. Do not replace it.'}
$template=Join-Path $root 'infrastructure/arm/flow-log-v2.json'
$argsCommon=@('--resource-group','NetworkWatcherRG','--name','soc-g3-v2-flow-log','--mode','Incremental','--template-file',$template,'--parameters',"vnetId=$vnet","storageId=$($st.id)","identityId=$($mi.id)")
function Confirm-Flow {
    param($Object)
    $ids=@($Object.identity.userAssignedIdentities.PSObject.Properties.Name)
    $p=$Object.properties
    if($Object.identity.type -ne 'UserAssigned' -or $ids.Count -ne 1 -or $ids[0] -ne $mi.id -or $p.targetResourceId -ne $vnet -or $p.storageId -ne $st.id -or $p.enabled -ne $true -or $p.retentionPolicy.enabled -ne $true -or $p.retentionPolicy.days -ne 3 -or $p.flowAnalyticsConfiguration.networkWatcherFlowAnalyticsConfiguration.enabled -ne $false){throw 'Unexpected flow log payload. Stop and review.'}
}
$preview=Get-AzJson (@('deployment','group','what-if')+$argsCommon+@('--no-pretty-print','--result-format','FullResourcePayloads'))
if($preview.status -and $preview.status -ne 'Succeeded'){throw 'What-If unsuccessful.'}
$changes=@($preview.changes|Where-Object {$_})
if(-not $changes.Count){$changes=@($preview.properties.changes|Where-Object {$_})}
$actions=@($changes|Where-Object {$_.changeType -notin @('Ignore','NoChange')})
foreach($a in $actions){Write-Host "$($a.changeType) $(($a.resourceId -split '/')[-1])"}
if($actions.Count -ne 1 -or $actions[0].changeType -ne 'Create' -or $actions[0].resourceId -ne $expected){throw 'Unexpected What-If actions. No deployment.'}
Confirm-Flow $actions[0].after
Write-Host 'Preview verified: 1 Create only, dedicated identity, 3-day retention, Traffic Analytics OFF.'
if(-not $DeployApprovedFlow){Write-Host 'Preview only. Approve costs and deployment before using -DeployApprovedFlow.';return}
$result=Get-AzJson (@('deployment','group','create')+$argsCommon)
if($result.properties.provisioningState -ne 'Succeeded'){throw 'Deployment not confirmed; inspect actual resources.'}
$live=Get-AzJson @('rest','--method','get','--url',"https://management.azure.com${expected}?api-version=2024-05-01")
Confirm-Flow $live
if($live.properties.provisioningState -ne 'Succeeded'){throw 'Live provisioning not confirmed.'}
Write-Host 'Flow log deployed and configuration verified. Raw log collection still requires genuine telemetry proof.'
