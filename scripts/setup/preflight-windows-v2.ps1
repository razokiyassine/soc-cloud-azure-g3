# Windows endpoint feasibility, no creation or price commitment.
$ErrorActionPreference='Stop'
$root=(Resolve-Path (Join-Path $PSScriptRoot '../..')).Path
$state=[IO.File]::ReadAllText((Join-Path $root 'infrastructure/terraform/terraform.tfstate'))|ConvertFrom-Json
$rg=@($state.resources|Where-Object {$_.type -eq 'azurerm_resource_group' -and $_.name -eq 'lab'}|ForEach-Object {$_.instances}|Where-Object {$_.attributes.name -eq 'rg-soc-cloud-g3'})
if($rg.Count -ne 1){throw 'Cannot identify lab.'}
$active=& az account show --query id -o tsv --only-show-errors
if($LASTEXITCODE -ne 0 -or $active -ne ($rg[0].attributes.id -split '/')[2]){throw 'Wrong subscription.'}
$region='italynorth'
$candidates=@('Standard_B2s_v2','Standard_B2ls_v2','Standard_B2ms','Standard_B2as_v2')
Write-Host '--- SKU eligibility (not capacity guarantee) ---'
$raw=& az vm list-skus --location $region --resource-type virtualMachines --all --query '[].{Name:name,Family:family,Restrictions:restrictions,Capabilities:capabilities}' -o json --only-show-errors
if($LASTEXITCODE -ne 0){throw 'SKU read failed.'}
$items=($raw -join "`n")|ConvertFrom-Json
$rows=@(foreach($item in $items){if($item.Name -in $candidates){
 [pscustomobject]@{Name=$item.Name;Family=$item.Family;vCPU=($item.Capabilities|Where-Object name -eq 'vCPUs').value;RAMGiB=($item.Capabilities|Where-Object name -eq 'MemoryGB').value;Restricted=@($item.Restrictions|Where-Object {$_}).Count -gt 0}
}})
$rows|Format-Table -AutoSize
Write-Host '--- Regional quota ---'
$quota=& az vm list-usage --location $region --query '[].{Name:name.value,Used:currentValue,Limit:limit}' -o json --only-show-errors
if($LASTEXITCODE -eq 0){($quota -join "`n")|ConvertFrom-Json|Where-Object {$_.Name -eq 'cores' -or $_.Name -in $rows.Family}|Format-Table -AutoSize}else{Write-Warning 'Quota unavailable.'}
Write-Host '--- Windows Server 2022 image evidence ---'
& az vm image show --location $region --urn 'MicrosoftWindowsServer:WindowsServer:2022-datacenter-g2:latest' --query '{Name:name,OS:osDiskImage.operatingSystem,Generation:hyperVGeneration,Plan:plan}' -o json --only-show-errors
if($LASTEXITCODE -ne 0){Write-Warning 'Image not verified.'}
Write-Host '--- Catalogue Windows VM compute rates (USD, 24h/48h) ---'
foreach($row in $rows|Where-Object {-not $_.Restricted}){
  try{
   $filter="serviceName eq 'Virtual Machines' and armRegionName eq '$region' and armSkuName eq '$($row.Name)' and priceType eq 'Consumption'"
   $uri='https://prices.azure.com/api/retail/prices?currencyCode=USD&$filter='+[uri]::EscapeDataString($filter)
   $prices=Invoke-RestMethod -Uri $uri -TimeoutSec 20
   $rates=@($prices.Items|Where-Object {$_.productName -match 'Windows' -and $_.meterName -notmatch 'Spot|Low Priority' -and $_.skuName -notmatch 'Spot|Low Priority|DevTest' -and $_.unitOfMeasure -eq '1 Hour'})
   if(-not $rates.Count){Write-Host "$($row.Name): no matching rate; check calculator."}
   else{$rates|ForEach-Object {[pscustomobject]@{SKU=$row.Name;Meter=$_.meterName;HourlyUSD=$_.retailPrice;USD24h=[math]::Round(24*$_.retailPrice,2);USD48h=[math]::Round(48*$_.retailPrice,2)}}|Format-Table -AutoSize}
  }catch{Write-Warning "$($row.Name): catalogue unavailable."}
}
Write-Host 'Compute only; excludes disk, outbound connectivity, monitoring and ingestion. No Windows resources created. Budget approval and exact plan required.'