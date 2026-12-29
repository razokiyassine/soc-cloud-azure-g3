# Preview only. One temporary 4 GiB VM, explicit egress, no inbound access.
$ErrorActionPreference='Stop'
$root=(Resolve-Path (Join-Path $PSScriptRoot '../..')).Path
$tf=Join-Path $root 'infrastructure/terraform'
$state=[IO.File]::ReadAllText((Join-Path $tf 'terraform.tfstate'))|ConvertFrom-Json
$cfg=[IO.File]::ReadAllText((Join-Path $tf 'terraform.tfvars.json'))|ConvertFrom-Json
$group=@($state.resources|Where-Object {$_.type -eq 'azurerm_resource_group' -and $_.name -eq 'lab'}|ForEach-Object {$_.instances})
if($group.Count -ne 1 -or $group[0].attributes.name -ne 'rg-soc-cloud-g3' -or $cfg.project_name -ne 'soc-cloud-g3' -or $cfg.location -ne 'italynorth' -or -not $cfg.enable_sentinel){throw 'Incorrect lab configuration.'}
$rg='rg-soc-cloud-g3';$region='italynorth';$sku='Standard_B2ls_v2';$rgId=[string]$group[0].attributes.id
$sub=($rgId -split '/')[2]
$active=& az account show --query id -o tsv --only-show-errors
if($LASTEXITCODE -ne 0 -or $active -ne $sub){throw 'Wrong subscription.'}
if(@($state.resources|Where-Object {$_.name -eq 'windows_v2' -and @($_.instances).Count -gt 0}).Count){throw 'Windows V2 resources already exist in state. Review separately.'}
function Read-AzJson([string[]]$argList){
  $raw=& az @argList -o json --only-show-errors
  if($LASTEXITCODE -ne 0 -or -not $raw){throw 'Azure read failed.'}
  # Windows PowerShell 5.1 can write a JSON array as a single pipeline object.
  # Emit individual rows consistently in both PS5.1 and PS7.
  $parsed=ConvertFrom-Json -InputObject ($raw -join "`n")
  foreach($item in @($parsed)){ $item }
}
$skus=@(Read-AzJson @('vm','list-skus','--location',$region,'--resource-type','virtualMachines','--size',$sku,'--all'))
$matched=@($skus|Where-Object {$_.name -eq $sku})
if($matched.Count -ne 1 -or @($matched[0].restrictions|Where-Object {$_}).Count){throw 'SKU unavailable or restricted.'}
$caps=$matched[0].capabilities
if(($caps|Where-Object name -eq 'vCPUs').value -ne '2' -or ($caps|Where-Object name -eq 'MemoryGB').value -ne '4' -or ($caps|Where-Object name -eq 'TrustedLaunchDisabled').value -eq 'True'){throw 'SKU size or Trusted Launch not compatible.'}
$quota=@(Read-AzJson @('vm','list-usage','--location',$region))
foreach($q in @('cores',$matched[0].family)){
  $entry=@($quota|Where-Object {$_.name.value -eq $q})
  if($entry.Count -ne 1){throw "Quota record missing or ambiguous: $q"}
  $limit=@($entry[0].limit);$used=@($entry[0].currentValue)
  if($limit.Count -ne 1 -or $used.Count -ne 1 -or $null -eq $limit[0] -or $null -eq $used[0]){throw "Invalid quota values: $q"}
  $remaining=([int]$limit[0])-([int]$used[0])
  Write-Host "Quota $q : $($used[0])/$($limit[0]) used, $remaining remaining."
  if($remaining -lt 2){throw "Insufficient quota: $q"}
}
$vnet=Read-AzJson @('network','vnet','show','-g',$rg,'-n','vnet-soc-cloud-g3')
if($vnet.id -ne "$rgId/providers/Microsoft.Network/virtualNetworks/vnet-soc-cloud-g3" -or @($vnet.addressSpace.addressPrefixes).Count -ne 1 -or $vnet.addressSpace.addressPrefixes[0] -ne '10.42.0.0/16' -or @($vnet.subnets).Count -ne 2){throw 'Unexpected VNet layout. Review subnet overlaps.'}
foreach($s in $vnet.subnets){
  $prefix=if($s.addressPrefix){$s.addressPrefix}else{$s.addressPrefixes -join ','}
  if(($s.name -eq 'snet-app' -and $prefix -eq '10.42.10.0/24') -or ($s.name -eq 'snet-test' -and $prefix -eq '10.42.20.0/24')){continue}
  throw 'Unexpected subnet; review before planning.'
}
$localFile=Join-Path $tf 'windows-v2.auto.tfvars.json'
if(Test-Path -LiteralPath $localFile){
  $options=[IO.File]::ReadAllText($localFile)|ConvertFrom-Json
}else{
  # Prefer a verified smaller Windows image if available. Otherwise use the known Gen2 SKU.
  $image=$null;$imageSku=$null
  foreach($candidate in @('2022-datacenter-smalldisk-g2','2022-datacenter-g2')){
    $raw=& az vm image show --location $region --urn "MicrosoftWindowsServer:WindowsServer:${candidate}:latest" -o json --only-show-errors 2>$null
    if($LASTEXITCODE -ne 0 -or -not $raw){continue}
    $i=($raw -join "`n")|ConvertFrom-Json
    if($i.hyperVGeneration -eq 'V2' -and $i.osDiskImage.operatingSystem -eq 'Windows' -and -not $i.plan -and $i.name -match '^\d+\.\d+\.\d+$'){$image=$i;$imageSku=$candidate;break}
  }
  if(-not $image){throw 'No compatible Windows image verified.'}
  $disk=if($imageSku -match 'smalldisk'){64}else{128}
  $bytes=New-Object byte[] 32
  $rng=[Security.Cryptography.RandomNumberGenerator]::Create()
  try{$rng.GetBytes($bytes)}finally{$rng.Dispose()}
  $options=[ordered]@{windows_v2_admin_password=('Aa1!'+[Convert]::ToBase64String($bytes));windows_v2_image_sku=$imageSku;windows_v2_image_version=$image.name;windows_v2_disk_gb=$disk}
  [IO.File]::WriteAllText($localFile,($options|ConvertTo-Json -Compress),[Text.UTF8Encoding]::new($false))
}
if($options.windows_v2_image_sku -notin @('2022-datacenter-smalldisk-g2','2022-datacenter-g2') -or $options.windows_v2_image_version -notmatch '^\d+\.\d+\.\d+$' -or $options.windows_v2_disk_gb -notin @(64,128) -or -not $options.windows_v2_admin_password){throw 'Invalid local Windows options.'}
$image=Read-AzJson @('vm','image','show','--location',$region,'--urn',"MicrosoftWindowsServer:WindowsServer:$($options.windows_v2_image_sku):$($options.windows_v2_image_version)")
if($image.hyperVGeneration -ne 'V2' -or $image.osDiskImage.operatingSystem -ne 'Windows' -or $image.plan -or ($image.osDiskImage.sizeInGb -and $image.osDiskImage.sizeInGb -gt $options.windows_v2_disk_gb)){throw 'Pinned image no longer compatible.'}
Write-Host "Verified: $sku, image $($options.windows_v2_image_sku) $($options.windows_v2_image_version), Standard SSD $($options.windows_v2_disk_gb) GiB."
Write-Host 'Compute quote from earlier preflight: USD 1.37/24h, 2.74/48h; excludes disk, public IP, outbound and ingestion. Verify full current cost before apply.'
function Retail([string]$filter){
  $url='https://prices.azure.com/api/retail/prices?currencyCode=USD&$filter='+[Uri]::EscapeDataString("armRegionName eq '$region' and priceType eq 'Consumption' and $filter")
  $page=Invoke-RestMethod -Uri $url -TimeoutSec 20
  @($page.Items)
}
try{
  $tier=if($options.windows_v2_disk_gb -eq 64){'E6'}else{'E10'}
  $compute=@(Retail "serviceName eq 'Virtual Machines' and armSkuName eq '$sku'"|Where-Object {$_.productName -match 'Windows' -and $_.meterName -notmatch 'Spot|Low Priority' -and $_.skuName -notmatch 'Spot|Low Priority|DevTest' -and $_.unitOfMeasure -eq '1 Hour'})
  $diskRates=@(Retail "serviceName eq 'Storage' and contains(productName, 'Standard SSD Managed Disks')"|Where-Object {$_.productName -notmatch 'ZRS' -and $_.meterName -eq "$tier LRS Disk" -and $_.unitOfMeasure -match 'Month'})
  $ipRates=@(Retail "serviceName eq 'Virtual Network' and contains(meterName, 'IP')"|Where-Object {$_.productName -eq 'IP Addresses' -and $_.meterName -eq 'Standard IPv4 Static Public IP' -and $_.unitOfMeasure -eq '1 Hour'})
  Write-Host 'Retail price candidates (USD, not a bill):'
  @($compute+$diskRates+$ipRates)|Select-Object productName,meterName,unitOfMeasure,retailPrice -Unique|Format-Table -AutoSize
  $cr=@($compute|Select-Object -ExpandProperty retailPrice -Unique);$dr=@($diskRates|Select-Object -ExpandProperty retailPrice -Unique);$ir=@($ipRates|Select-Object -ExpandProperty retailPrice -Unique)
  if($cr.Count -eq 1 -and $dr.Count -eq 1 -and $ir.Count -eq 1){
    $hour=[double]$cr[0]+([double]$dr[0]/730)+[double]$ir[0]
    Write-Host ('Base estimate compute+disk+IP: USD {0:N2}/24h, {1:N2}/48h; excludes other disk meters, transactions, outbound and logs.' -f (24*$hour),(48*$hour))
  }else{Write-Warning 'Incomplete or ambiguous fixed resource rates. Confirm disk/IP cost in Azure Pricing Calculator before apply.'}
}catch{Write-Warning 'Retail quote unavailable; confirm disk/IP cost before apply.'}
Write-Host 'Private random credential stored in ignored local tfvars; state and plan are sensitive. Never publish them.'
$env:ARM_SUBSCRIPTION_ID=$sub
Push-Location $tf
try{
  $plan='tfplan-v2-windows-'+[guid]::NewGuid().ToString('N').Substring(0,8)
  & terraform plan '-var=enable_v2_windows=true' '-target=azurerm_monitor_data_collection_rule_association.windows_v2' "-out=$plan"
  if($LASTEXITCODE -ne 0){throw 'Plan failed; do not apply.'}
  $raw=& terraform show -json $plan
  if($LASTEXITCODE -ne 0){throw 'Plan inspection failed.'}
  $p=($raw -join "`n")|ConvertFrom-Json
  $expected=@('azurerm_subnet','azurerm_network_security_group','azurerm_subnet_network_security_group_association','azurerm_public_ip','azurerm_network_interface','azurerm_windows_virtual_machine','azurerm_monitor_data_collection_rule','azurerm_virtual_machine_extension','azurerm_monitor_data_collection_rule_association')|ForEach-Object {"$_.windows_v2[0]"}
  $changes=@($p.resource_changes|Where-Object {$_.mode -eq 'managed' -and ($_.change.actions -join ',') -ne 'no-op'})
  if($p.errored -or -not $p.applyable -or $changes.Count -ne 9 -or @($changes|Where-Object {$_.address -notin $expected -or ($_.change.actions -join ',') -ne 'create'}).Count){throw 'Unexpected plan changes. DO NOT APPLY.'}
  $vm=($changes|Where-Object type -eq 'azurerm_windows_virtual_machine').change.after
  $nsg=($changes|Where-Object type -eq 'azurerm_network_security_group').change.after
  if($vm.size -ne $sku -or -not $vm.secure_boot_enabled -or -not $vm.vtpm_enabled -or $vm.os_disk[0].storage_account_type -ne 'StandardSSD_LRS' -or @($nsg.security_rule|Where-Object {$_.direction -eq 'Inbound' -and $_.access -ne 'Deny'}).Count -or @($nsg.security_rule|Where-Object {$_.name -eq 'Deny-all-inbound' -and $_.access -eq 'Deny' -and $_.destination_port_range -eq '*'}).Count -ne 1){throw 'VM or isolation checks failed; DO NOT APPLY.'}
  Write-Host 'Verified: 9 new Windows-only resources, 0 updates/deletes. No public inbound access, no changes to Linux, existing NSGs, policies or workflows.'
  Write-Host "Preview only. Verified plan: $plan. Review credit and complete estimate before approval."
}finally{Pop-Location}
