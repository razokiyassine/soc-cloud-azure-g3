param([switch]$DeployApprovedDeveloper)
# Default is a read-only ARM What-If. Explicit switch required for a single Developer host.
$ErrorActionPreference='Stop'
$root=(Resolve-Path (Join-Path $PSScriptRoot '../..')).Path
$rg='rg-soc-cloud-g3'
$name='bas-soc-cloud-g3-v2'
$template=Join-Path $root 'infrastructure/arm/bastion-developer-v2.json'
$state=[IO.File]::ReadAllText((Join-Path $root 'infrastructure/terraform/terraform.tfstate'))|ConvertFrom-Json
$group=@($state.resources|Where-Object {$_.type -eq 'azurerm_resource_group' -and $_.name -eq 'lab'}|ForEach-Object {$_.instances}|Where-Object {$_.attributes.name -eq $rg})
if($group.Count -ne 1){throw 'Cannot identify lab group in state.'}
$subscription=([string]$group[0].attributes.id -split '/')[2]
$active=& az account show --query id -o tsv --only-show-errors
if($LASTEXITCODE -ne 0 -or ([string]$active).Trim() -ne $subscription){throw 'Wrong subscription.'}
$rgId=[string]$group[0].attributes.id
$expected="$rgId/providers/Microsoft.Network/bastionHosts/$name"
$vnet="$rgId/providers/Microsoft.Network/virtualNetworks/vnet-soc-cloud-g3"
$location=& az resource show --ids $vnet --api-version 2024-07-01 --query location -o tsv --only-show-errors
if($LASTEXITCODE -ne 0 -or $location -ne 'italynorth'){throw 'Existing VNet not verified in Italy North.'}
$old=& az resource list -g $rg --resource-type Microsoft.Network/bastionHosts --query '[].name' -o tsv --only-show-errors
if($LASTEXITCODE -ne 0 -or @($old|Where-Object {$_}).Count -ne 0){throw 'Existing Bastion or unavailable inventory. Stop; never replace or upgrade it automatically.'}
$publicIp=([string](Invoke-RestMethod 'https://api.ipify.org' -TimeoutSec 15)).Trim()
$ip=$null
if($publicIp -notmatch '^\d{1,3}(\.\d{1,3}){3}$' -or -not [Net.IPAddress]::TryParse($publicIp,[ref]$ip) -or $ip.AddressFamily -ne [Net.Sockets.AddressFamily]::InterNetwork){throw 'Current IPv4 not verified.'}
$bytes=$ip.GetAddressBytes()
if($bytes[0] -in @(0,10,127) -or $bytes[0] -ge 224 -or ($bytes[0] -eq 169 -and $bytes[1] -eq 254) -or ($bytes[0] -eq 172 -and $bytes[1] -ge 16 -and $bytes[1] -le 31) -or ($bytes[0] -eq 192 -and $bytes[1] -eq 168) -or ($bytes[0] -eq 100 -and $bytes[1] -ge 64 -and $bytes[1] -le 127)){throw 'Expected public IPv4.'}
$cidr="$publicIp/32"
$argsCommon=@('--resource-group',$rg,'--name','soc-g3-v2-bastion-developer','--mode','Incremental','--template-file',$template,'--parameters',"adminCidr=$cidr",'--only-show-errors')
Write-Host 'Developer SKU only | existing VNet | current administrator IPv4 /32 (hidden) | no NSG/subnet/public IP creation or change.'
$raw=& az deployment group what-if @argsCommon --no-pretty-print --result-format FullResourcePayloads -o json
if($LASTEXITCODE -ne 0){throw 'What-If failed. Stop; do not substitute another SKU.'}
$preview=($raw -join "`n")|ConvertFrom-Json
if($preview.status -and $preview.status -ne 'Succeeded'){throw 'What-If not successful.'}
$changes=@($preview.changes|Where-Object {$_})
if(-not $changes.Count){$changes=@($preview.properties.changes|Where-Object {$_})}
$actions=@($changes|Where-Object {$_.changeType -notin @('Ignore','NoChange')})
foreach($a in $actions){Write-Host ("{0} {1}" -f $a.changeType, (($a.resourceId -split '/')[-1]))}
if($actions.Count -ne 1 -or $actions[0].changeType -ne 'Create' -or $actions[0].resourceId -ne $expected){throw 'Unexpected What-If actions. Do not deploy.'}
if($actions[0].after.sku.name -ne 'Developer' -or $actions[0].after.properties.virtualNetwork.id -ne $vnet){throw 'What-If payload SKU or VNet not verified.'}
$rules=@($actions[0].after.properties.networkAcls.ipRules|Where-Object {$_})
if($rules.Count -ne 1 -or $rules[0].addressPrefix -ne $cidr){throw 'What-If ACL not verified.'}
Write-Host 'Preview verified: 1 Create, 0 Modify, 0 Delete; Developer and /32 ACL verified.'
if(-not $DeployApprovedDeveloper){Write-Host 'Preview only. No cloud resource created. Request approval before deployment.';return}
Write-Host 'Explicit approval supplied. Deploying Developer only after verified fresh preview.'
$result=& az deployment group create @argsCommon --query properties.provisioningState -o tsv
if($LASTEXITCODE -ne 0 -or $result -ne 'Succeeded'){throw 'Deployment not confirmed. Stop and inspect inventory.'}
$liveRaw=& az resource show --ids $expected --api-version 2024-07-01 -o json --only-show-errors
if($LASTEXITCODE -ne 0){throw 'Deployment verification unavailable.'}
$live=($liveRaw -join "`n")|ConvertFrom-Json
$liveRules=@($live.properties.networkAcls.ipRules|Where-Object {$_})
if($live.sku.name -ne 'Developer' -or $live.properties.provisioningState -ne 'Succeeded' -or $live.properties.virtualNetwork.id -ne $vnet -or $liveRules.Count -ne 1 -or $liveRules[0].addressPrefix -ne $cidr){throw 'Unexpected live configuration. Stop and inspect; do not connect.'}
Write-Host 'Bastion Developer created and verified; ACL /32. No NSG changes. Test portal SSH before any removal of public SSH.'
