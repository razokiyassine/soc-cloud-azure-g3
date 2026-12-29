param([switch]$UpdateApprovedBrowserIp,[switch]$UpdateApprovedClientPool)
# Compare current browser IPv4 to the lab Bastion ACL. By default no resource changes.
$ErrorActionPreference='Stop'
if($UpdateApprovedBrowserIp -and $UpdateApprovedClientPool){throw 'Choose a single ACL update mode.'}
$root=(Resolve-Path (Join-Path $PSScriptRoot '../..')).Path
$rg='rg-soc-cloud-g3'
$name='bas-soc-cloud-g3-v2'
$state=[IO.File]::ReadAllText((Join-Path $root 'infrastructure/terraform/terraform.tfstate'))|ConvertFrom-Json
$group=@($state.resources|Where-Object {$_.type -eq 'azurerm_resource_group' -and $_.name -eq 'lab'}|ForEach-Object {$_.instances}|Where-Object {$_.attributes.name -eq $rg})
if($group.Count -ne 1){throw 'Lab group missing in state.'}
$rgId=[string]$group[0].attributes.id
$subscription=($rgId -split '/')[2]
$active=& az account show --query id -o tsv --only-show-errors
if($LASTEXITCODE -ne 0 -or ([string]$active).Trim() -ne $subscription){throw 'Wrong subscription.'}
$expected="$rgId/providers/Microsoft.Network/bastionHosts/$name"
$vnet="$rgId/providers/Microsoft.Network/virtualNetworks/vnet-soc-cloud-g3"
function Get-VerifiedBastion {
    $raw=& az resource show --ids $expected --api-version 2024-07-01 -o json --only-show-errors
    if($LASTEXITCODE -ne 0){throw 'Bastion unavailable.'}
    $b=($raw -join "`n")|ConvertFrom-Json
    if($b.sku.name -ne 'Developer' -or $b.location -ne 'italynorth' -or $b.properties.virtualNetwork.id -ne $vnet -or $b.properties.provisioningState -ne 'Succeeded'){throw 'Existing lab Bastion not verified.'}
    return $b
}
function Get-PublicIPv4([string]$value) {
    $value=$value.Trim()
    $ip=$null
    if($value -notmatch '^\d{1,3}(\.\d{1,3}){3}$' -or -not [Net.IPAddress]::TryParse($value,[ref]$ip) -or $ip.AddressFamily -ne [Net.Sockets.AddressFamily]::InterNetwork){throw 'Expected IPv4 without CIDR.'}
    $b=$ip.GetAddressBytes()
    if($b[0] -in @(0,10,127) -or $b[0] -ge 224 -or ($b[0] -eq 169 -and $b[1] -eq 254) -or ($b[0] -eq 172 -and $b[1] -ge 16 -and $b[1] -le 31) -or ($b[0] -eq 192 -and $b[1] -eq 168) -or ($b[0] -eq 100 -and $b[1] -ge 64 -and $b[1] -le 127)){throw 'Expected public IPv4.'}
    return $ip.ToString()
}
function Get-ClientPool([string]$ipv4) {
    $bytes=([Net.IPAddress]::Parse((Get-PublicIPv4 $ipv4))).GetAddressBytes()
    # /22 is the smallest single CIDR covering the four adjacent /24s observed in the lab.
    return ('{0}.{1}.{2}.0/22' -f $bytes[0],$bytes[1],([int]$bytes[2] -band 252))
}
$live=Get-VerifiedBastion
$old=@($live.properties.networkAcls.ipRules|Where-Object {$_})
if($old.Count -ne 1 -or $old[0].addressPrefix -notmatch '/(32|22)$'){throw 'Unexpected live ACL. Do not overwrite.'}
$oldIp=Get-PublicIPv4 (($old[0].addressPrefix -split '/')[0])
$pool=Get-ClientPool $oldIp
if($old[0].addressPrefix -ne "$oldIp/32" -and $old[0].addressPrefix -ne $pool){throw 'Unexpected existing ACL prefix.'}
$shell=Get-PublicIPv4 ([string](Invoke-RestMethod 'https://api.ipify.org' -TimeoutSec 15))
if($UpdateApprovedClientPool){
    if((Get-ClientPool $shell) -ne $pool){throw 'Current shell IP is outside the observed /22 pool. No update.'}
    $browser=$null
    $cidr=$pool
    Write-Host 'Approved lab-only rotating client pool mode: one /22 (1024 addresses), derived from existing ACL.'
    Write-Host 'Current shell belongs to that pool; no browser IP entry needed. Azure/SSH authentication remains required.'
}else{
    $browser=Get-PublicIPv4 (Read-Host 'Paste IPv4 shown by https://api.ipify.org in the SAME browser as Azure Portal (do not paste in chat)')
    $cidr="$browser/32"
Write-Host "Browser IPv4 matches ACL: $($cidr -eq $old[0].addressPrefix)"
Write-Host "PowerShell IPv4 matches ACL: $("$shell/32" -eq $old[0].addressPrefix)"
Write-Host "Browser and PowerShell IPv4 match: $($browser -eq $shell)"
}
# Never permit a lab VM public IP in place of the actual client address.
$labIps=& az network public-ip list -g $rg --query '[].ipAddress' -o tsv --only-show-errors
if($LASTEXITCODE -ne 0){throw 'Cannot verify lab public IP inventory.'}
if($browser -and $browser -in @($labIps)){throw 'Input is a lab VM public IP, not the browser client IP. No change.'}
if($UpdateApprovedClientPool){
    foreach($labIp in @($labIps|Where-Object {$_})){
        if((Get-ClientPool $labIp) -eq $cidr){throw 'Client pool overlaps a lab VM public IP. No update.'}
    }
}
if($UpdateApprovedBrowserIp -and $browser -ne $shell){throw 'Browser and shell public IP differ; use a stable connection and retry. No change.'}
if($cidr -eq $old[0].addressPrefix){Write-Host 'Requested ACL already configured. No update. If portal still rejects, check browser network/proxy/IPv6; do not widen further.';return}
$dns=[string]$live.properties.dnsName
if([string]::IsNullOrWhiteSpace($dns) -or [Uri]::CheckHostName($dns) -ne [UriHostNameType]::Dns){throw 'Existing Azure-generated Bastion DNS endpoint not verified. No update.'}
Write-Host 'Preserving existing Azure-generated DNS endpoint (not displayed).'
$template=Join-Path $root 'infrastructure/arm/bastion-developer-acl-v2.json'
$argsCommon=@('--resource-group',$rg,'--name','soc-g3-v2-bastion-acl','--mode','Incremental','--template-file',$template,'--parameters',"adminCidr=$cidr","existingDnsName=$dns",'--only-show-errors')
$raw=& az deployment group what-if @argsCommon --no-pretty-print --result-format FullResourcePayloads -o json
if($LASTEXITCODE -ne 0){throw 'ACL What-If failed.'}
$preview=($raw -join "`n")|ConvertFrom-Json
if($preview.status -and $preview.status -ne 'Succeeded'){throw 'What-If not successful.'}
$changes=@($preview.changes|Where-Object {$_})
if(-not $changes.Count){$changes=@($preview.properties.changes|Where-Object {$_})}
$actions=@($changes|Where-Object {$_.changeType -notin @('Ignore','NoChange')})
foreach($a in $actions){Write-Host ("{0} {1}" -f $a.changeType, (($a.resourceId -split '/')[-1]))}
if($actions.Count -ne 1 -or $actions[0].changeType -ne 'Modify' -or $actions[0].resourceId -ne $expected){throw 'Unexpected What-If actions. No update.'}
$a=$actions[0]
$delta=@($a.delta|Where-Object {$_.propertyChangeType -ne 'NoEffect'})
$delta|ForEach-Object {Write-Host "What-If changed path: $($_.path)"}
if(-not $delta.Count -or @($delta|Where-Object {$_.path -notmatch '^properties\.networkAcls(?:\.|\[|$)'}).Count){throw 'Non-ACL or unknown changes. No update.'}
$rules=@($a.after.properties.networkAcls.ipRules|Where-Object {$_})
if($a.after.sku.name -ne 'Developer' -or $a.after.properties.virtualNetwork.id -ne $vnet -or $a.after.properties.dnsName -cne $dns -or $rules.Count -ne 1 -or $rules[0].addressPrefix -ne $cidr){throw 'What-If SKU, VNet, DNS endpoint or new ACL not verified.'}
Write-Host 'Preview verified: 1 Modify (only ACL); one requested CIDR.'
if(-not ($UpdateApprovedBrowserIp -or $UpdateApprovedClientPool)){Write-Host 'Preview only. No resource changed.';return}
$current=Get-VerifiedBastion
if(@($current.properties.networkAcls.ipRules).Count -ne 1 -or $current.properties.networkAcls.ipRules[0].addressPrefix -ne $old[0].addressPrefix -or $current.properties.dnsName -cne $dns -or $current.etag -ne $live.etag){throw 'Resource changed concurrently. No update.'}
$status=& az deployment group create @argsCommon --query properties.provisioningState -o tsv
if($LASTEXITCODE -ne 0 -or $status -ne 'Succeeded'){throw 'Update not confirmed.'}
$verified=Get-VerifiedBastion
if(@($verified.properties.networkAcls.ipRules).Count -ne 1 -or $verified.properties.networkAcls.ipRules[0].addressPrefix -ne $cidr -or $verified.properties.dnsName -cne $dns){throw 'ACL or DNS endpoint verification failed.'}
if($UpdateApprovedClientPool){Write-Host 'ACL replaced with one /22 client pool, verified; SKU Developer and DNS endpoint preserved. No NSG changes.'}
else{Write-Host 'ACL replaced with one browser /32, verified; SKU Developer and DNS endpoint preserved. No NSG changes.'}
