# J4: read-only inventory and retail pricing. No cloud resources or providers are modified.
$ErrorActionPreference='Stop'
$root=(Resolve-Path (Join-Path $PSScriptRoot '../..')).Path
$state=[IO.File]::ReadAllText((Join-Path $root 'infrastructure/terraform/terraform.tfstate'))|ConvertFrom-Json
$rg=@($state.resources|Where-Object {$_.type -eq 'azurerm_resource_group' -and $_.name -eq 'lab'}|ForEach-Object {$_.instances}|Where-Object {$_.attributes.name -eq 'rg-soc-cloud-g3'})
if($rg.Count -ne 1){throw 'Cannot identify lab resource group.'}
$rgId=[string]$rg[0].attributes.id
$subscription=($rgId -split '/')[2]
$active=& az account show --query id -o tsv --only-show-errors
if($LASTEXITCODE -ne 0 -or ([string]$active).Trim() -ne $subscription){throw 'Wrong subscription.'}
$group='rg-soc-cloud-g3'
$region='italynorth'
function Read-AzJson {
    param([string[]]$Arguments)
    $raw=& az @Arguments -o json --only-show-errors
    if($LASTEXITCODE -ne 0){throw "Azure read failed: $($Arguments[0]) $($Arguments[1])"}
    if(-not $raw){throw 'Empty response from Azure CLI.'}
    ConvertFrom-Json -InputObject ($raw -join "`n")
}
Write-Host 'Verified lab subscription.'
Write-Host "`n--- Required providers ---"
foreach($provider in @('Microsoft.Network','Microsoft.Storage','Microsoft.ManagedIdentity','Microsoft.Insights','Microsoft.OperationalInsights')){
    $status=& az provider show -n $provider --query registrationState -o tsv --only-show-errors
    if($LASTEXITCODE -ne 0){throw "Cannot inspect $provider."}
    Write-Host "${provider}: $status"
}
Write-Host "`n--- Target VNet and subnets ---"
& az network vnet show -g $group -n vnet-soc-cloud-g3 --query '{Name:name,Location:location,State:provisioningState,Subnets:subnets[].name}' -o json --only-show-errors
if($LASTEXITCODE -ne 0){throw 'Target VNet unavailable.'}
Write-Host "`n--- Regional Network Watcher inventory ---"
$watchRaw=Read-AzJson -Arguments @('network','watcher','list')
$watchers=@($watchRaw|Where-Object {$_ -and $_.location -eq $region})
if($watchers.Count -eq 0){Write-Warning 'No regional watcher found. No creation attempted.'}
elseif($watchers.Count -ne 1){throw 'Ambiguous regional Network Watcher.'}
else {
    $watch=$watchers[0]
    $watch|Select-Object name,location,resourceGroup,provisioningState|Format-Table -AutoSize
    $watchId=[string]$watch.id
    if($watchId -notmatch "^/subscriptions/$subscription/resourceGroups/[^/]+/providers/Microsoft.Network/networkWatchers/[^/]+$"){throw 'Invalid watcher resource ID.'}
    Write-Host "`n--- Existing regional flow logs (no mutation) ---"
    $uri="https://management.azure.com${watchId}/flowLogs?api-version=2024-05-01"
    $logs=@()
    do{
        $page=Read-AzJson -Arguments @('rest','--method','get','--url',$uri)
        $logs+=@($page.value|Where-Object {$_})
        $uri=$page.nextLink
        if($uri -and ([uri]$uri).Host -ne 'management.azure.com'){throw 'Unexpected flow log pagination host.'}
    }while($uri)
    Write-Host "Regional flow logs: $($logs.Count)"
    $logs|Select-Object name,@{n='LabTarget';e={$_.properties.targetResourceId -like "$rgId/*"}},@{n='TargetType';e={($_.properties.targetResourceId -split '/')[7]}},@{n='Enabled';e={$_.properties.enabled}},@{n='RetentionDays';e={$_.properties.retentionPolicy.days}},@{n='TrafficAnalytics';e={$_.properties.flowAnalyticsConfiguration.networkWatcherFlowAnalyticsConfiguration.enabled}}|Format-Table -AutoSize
}
Write-Host "`n--- V1 storage security (do not relax) ---"
& az storage account show -g $group -n stsoccloudg300000000 --query '{Region:location,Kind:kind,SKU:sku.name,HTTPS:enableHttpsTrafficOnly,PublicBlob:allowBlobPublicAccess,SharedKey:allowSharedKeyAccess,NetworkDefault:networkRuleSet.defaultAction,Bypass:networkRuleSet.bypass}' -o json --only-show-errors
if($LASTEXITCODE -ne 0){throw 'Existing storage unavailable.'}
Write-Host "`n--- Existing Log Analytics ---"
& az monitor log-analytics workspace show -g $group -n law-soc-cloud-g3-00000000 --query '{Region:location,SKU:sku.name,RetentionDays:retentionInDays,DailyCapGB:workspaceCapping.dailyQuotaGb}' -o json --only-show-errors
if($LASTEXITCODE -ne 0){throw 'Workspace unavailable.'}
Write-Host "`n--- Network Watcher retail price candidates (USD) ---"
try{
    $filter=[uri]::EscapeDataString("armRegionName eq '$region' and serviceName eq 'Network Watcher' and priceType eq 'Consumption'")
    $url='https://prices.azure.com/api/retail/prices?currencyCode=USD&$filter='+$filter
    $items=@()
    for($i=0;$url -and $i -lt 10;$i++){
        $page=Invoke-RestMethod -Uri $url -TimeoutSec 25
        $items+=@($page.Items|Where-Object {$_})
        $url=$page.NextPageLink
        if($url -and ([uri]$url).Host -ne 'prices.azure.com'){throw 'Unexpected pricing pagination host.'}
    }
    if($url){throw 'Retail pagination not completed.'}
    if($items.Count){
        $items|Select-Object productName,skuName,meterName,unitOfMeasure,retailPrice,tierMinimumUnits|Sort-Object productName,meterName,tierMinimumUnits -Unique|Format-Table -AutoSize -Wrap
    }else{Write-Warning 'No regional Network Watcher meters returned. Verify pricing calculator before deployment.'}
}catch{Write-Warning 'Retail catalogue unavailable. Verify pricing manually.'}
Write-Host 'Flow log collection, storage, operations and Traffic Analytics may incur separate charges.'
Write-Host 'No new storage, identity, watcher, flow log, Traffic Analytics or firewall has been created.'
