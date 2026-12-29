# Read-only flow log evidence through Azure management/metrics APIs.
# No data-plane access grant, public endpoint changes or storage key usage.
$ErrorActionPreference='Stop'
$root=(Resolve-Path (Join-Path $PSScriptRoot '../..')).Path
$state=[IO.File]::ReadAllText((Join-Path $root 'infrastructure/terraform/terraform.tfstate'))|ConvertFrom-Json
function Read-AzJson {
    param([string[]]$Arguments)
    $raw=& az @Arguments -o json --only-show-errors
    if($LASTEXITCODE -ne 0 -or -not $raw){throw "Azure read failed: $($Arguments[0]) $($Arguments[1])"}
    ConvertFrom-Json -InputObject ($raw -join "`n")
}
$rg=@($state.resources|Where-Object {$_.type -eq 'azurerm_resource_group' -and $_.name -eq 'lab'}|ForEach-Object {$_.instances})
$storage=@($state.resources|Where-Object {$_.type -eq 'azurerm_storage_account' -and $_.name -eq 'flow_v2'}|ForEach-Object {$_.instances})
$mi=@($state.resources|Where-Object {$_.type -eq 'azurerm_user_assigned_identity' -and $_.name -eq 'flow_v2'}|ForEach-Object {$_.instances})
if($rg.Count -ne 1 -or $storage.Count -ne 1 -or $mi.Count -ne 1 -or $rg[0].attributes.name -ne 'rg-soc-cloud-g3'){throw 'Expected applied lab dependencies.'}
$rgId=[string]$rg[0].attributes.id
$sub=($rgId -split '/')[2]
$active=& az account show --query id -o tsv --only-show-errors
if($LASTEXITCODE -ne 0 -or $active -ne $sub){throw 'Wrong subscription.'}
$st=$storage[0].attributes
if($st.name -notmatch '^stflowg3v2[a-f0-9]{8}$' -or $st.id -ne "$rgId/providers/Microsoft.Storage/storageAccounts/$($st.name)"){throw 'Unexpected storage account.'}
$flowId="/subscriptions/$sub/resourceGroups/NetworkWatcherRG/providers/Microsoft.Network/networkWatchers/NetworkWatcher_italynorth/flowLogs/fl-vnet-soc-cloud-g3-v2"
$f=Read-AzJson @('rest','--method','get','--url',"https://management.azure.com${flowId}?api-version=2024-05-01")
$ids=@($f.identity.userAssignedIdentities.PSObject.Properties.Name)
if($f.properties.provisioningState -ne 'Succeeded' -or $f.properties.enabled -ne $true -or $f.properties.targetResourceId -ne "$rgId/providers/Microsoft.Network/virtualNetworks/vnet-soc-cloud-g3" -or $f.properties.storageId -ne $st.id -or $f.identity.type -ne 'UserAssigned' -or $ids.Count -ne 1 -or $ids[0] -ne $mi[0].attributes.id){throw 'Live flow log configuration mismatch.'}
[pscustomobject]@{FlowLog=$f.name;State=$f.properties.provisioningState;Enabled=$f.properties.enabled;Identity='Dedicated UAMI';RetentionDays=$f.properties.retentionPolicy.days;TrafficAnalytics=$f.properties.flowAnalyticsConfiguration.networkWatcherFlowAnalyticsConfiguration.enabled;Storage=$st.name}|Format-List
$blobId="$($st.id)/blobServices/default"
$c=Read-AzJson @('rest','--method','get','--url',"https://management.azure.com${blobId}/containers?api-version=2023-05-01")
if($c.nextLink){throw 'Paginated container inventory needs review.'}
$containers=@($c.value|Where-Object {$_})
$expected=@($containers|Where-Object {$_.name -eq 'insights-logs-flowlogflowevent'})
$private=($expected.Count -eq 1 -and $expected[0].properties.publicAccess -in @('None',$null))
Write-Host "Expected flow-log container exists: $($expected.Count -eq 1); private: $private"
if($containers.Count){$containers|Select-Object name,@{n='PublicAccess';e={$_.properties.publicAccess}}|Format-Table -AutoSize}
Write-Host "`n--- Storage platform metrics (hourly; may lag) ---"
$rows=@(foreach($metric in @('BlobCount','BlobCapacity')){
    try {
        $m=Read-AzJson @('monitor','metrics','list','--resource',$blobId,'--metric',$metric,'--aggregation','Average','--interval','PT1H','--offset','6h')
        $points=@($m.value|ForEach-Object {$_.timeseries}|ForEach-Object {$_.data}|Where-Object {$null -ne $_.average}|Sort-Object timeStamp -Descending)
        if($points.Count){[pscustomobject]@{Metric=$metric;Value=$points[0].average;TimestampUTC=$points[0].timeStamp;State='Observed'}}
        else{[pscustomobject]@{Metric=$metric;Value=$null;TimestampUTC=$null;State='Pending'}}
    }catch{[pscustomobject]@{Metric=$metric;Value=$null;TimestampUTC=$null;State='Unavailable'}}
})
$rows|Format-Table -AutoSize
$positive=@($rows|Where-Object {$_.State -eq 'Observed' -and $_.Value -gt 0})
if($private -and $containers.Count -eq 1 -and $positive.Count -eq 2){Write-Host 'Storage evidence observed: expected private container and nonzero blob count/capacity. Flow tuple content not verified.'}
else{Write-Host 'Storage delivery not yet confirmed. Wait for metrics and retry; do not weaken storage network controls.'}
Write-Host "`n--- Recent blob ingestion (platform metrics, per minute, last 2h) ---"
try {
    $ing=Read-AzJson @('monitor','metrics','list','--resource',$blobId,'--metric','Ingress','--aggregation','Total','--interval','PT1M','--offset','2h')
    $points=@($ing.value|ForEach-Object {$_.timeseries}|ForEach-Object {$_.data}|Where-Object {$null -ne $_.total})
    if($points.Count){
        $bytes=($points|Measure-Object -Property total -Sum).Sum
        Write-Host "Ingress last 2h (bytes, not billable flow volume): $bytes"
    }else{Write-Host 'Ingress metric pending.'}
    $ops=Read-AzJson @('monitor','metrics','list','--resource',$blobId,'--metric','Transactions','--aggregation','Total','--interval','PT1M','--offset','2h','--filter',"ResponseType eq 'Success' and ApiName eq '*'")
    $writes=@(foreach($series in @($ops.value|ForEach-Object {$_.timeseries})){
        $api=@($series.metadatavalues|Where-Object {$_.name.value -eq 'ApiName'}|ForEach-Object {$_.value})|Select-Object -First 1
        if($api -notin @('PutBlob','PutBlock','PutBlockList','AppendBlock')){continue}
        $vals=@($series.data|Where-Object {$null -ne $_.total})
        if($vals.Count){[pscustomobject]@{Operation=$api;SuccessfulTransactions=($vals|Measure-Object total -Sum).Sum}}
    })
    if($writes.Count){$writes|Format-Table -AutoSize}else{Write-Host 'No successful blob-write metric series observed yet.'}
    if($private -and $containers.Count -eq 1 -and @($writes|Where-Object {$_.SuccessfulTransactions -gt 0}).Count){Write-Host 'Successful write operations observed on dedicated storage; flow tuple content not verified.'}
}catch{Write-Warning 'Minute metrics unavailable; retry later. No storage controls changed.'}
Write-Host 'No raw payload read, no Azure resources changed.'
