param([ValidateRange(1,10)][int]$MaxRegions = 5)

# Read-only discovery. No resource or policy changes. ASCII output for Windows PowerShell 5.1.
$ErrorActionPreference = 'Stop'
if (-not (Get-Command az -ErrorAction SilentlyContinue)) { throw 'Azure CLI not found.' }

function Read-AzJson {
    param([string[]]$Arguments)
    $raw = & az @Arguments --only-show-errors -o json
    if ($LASTEXITCODE -ne 0) { throw ('Azure CLI failed: ' + ($Arguments -join ' ')) }
    if ($raw) {
        # Windows PowerShell 5.1 emits a whole JSON array as ONE pipeline object.
        # Enumerate explicitly so each SKU/quota/policy becomes a separate item.
        $decoded = ($raw -join "`n") | ConvertFrom-Json
        foreach ($entry in $decoded) { if ($null -ne $entry) { $entry } }
    }
}

$account = Read-AzJson @('account','show','--query','{name:name,state:state,id:id}')
if ($account.name -notmatch 'Student' -or $account.state -ne 'Enabled') {
    throw 'The active subscription is not an enabled Azure for Students subscription.'
}
Write-Host ('Subscription: ' + $account.name + ' / ' + $account.state)

Write-Host "`n--- Compute provider ---"
$provider = Read-AzJson @('provider','show','--namespace','Microsoft.Compute','--query','registrationState')
Write-Host $provider
if ($provider -eq 'NotRegistered' -or $provider -eq 'Unregistered') {
    throw 'Register Microsoft.Compute first, then rerun this read-only script.'
}
if ($provider -eq 'Registering') { Write-Warning 'Registration is still ongoing. Empty quota/SKU data is not conclusive.' }

Write-Host "`n--- Location policies visible to this subscription ---"
$allowed = @()
$hasAllowedPolicy = $false
try {
    $assignments = @(Read-AzJson @('policy','assignment','list','--scope',('/subscriptions/' + $account.id),'--query','[].{name:displayName,parameters:parameters,enforcementMode:enforcementMode}'))
    $locationPolicies = @($assignments | Where-Object { $_.name -match '(?i)location|region|emplacement' })
    if ($locationPolicies.Count -eq 0) { Write-Host 'No location policy visible; this does NOT prove unrestricted deployment.' }
    foreach ($policy in $locationPolicies) {
        Write-Host ('Policy: ' + $policy.name)
        if ($policy.parameters) {
            foreach ($param in $policy.parameters.PSObject.Properties) {
                if ($param.Name -match '(?i)location|region|emplacement' -and $param.Value.value -is [array]) {
                    $regions = @($param.Value.value | Where-Object { $_ -is [string] -and $_ -match '^[a-z0-9]+$' })
                    if ($regions.Count) {
                        Write-Host ('  ' + $param.Name + ': ' + ($regions -join ', '))
                        # Use an explicit allowed-locations assignment only as a conservative filter.
                        if ($policy.name -match '(?i)allowed.*(location|region)' -and $policy.name -notmatch '(?i)resource group' -and $policy.enforcementMode -ne 'DoNotEnforce') {
                            if (-not $hasAllowedPolicy) { $allowed = $regions; $hasAllowedPolicy = $true }
                            else { $allowed = @($allowed | Where-Object { $_ -in $regions }) }
                        }
                    }
                }
            }
        }
    }
} catch { Write-Warning 'Location-policy read unavailable. Results will remain conditional on policy validation.' }

function Get-Candidates {
    param([string]$Region)
    # Explicit region and --all expose restricted SKUs instead of hiding them.
    $items = @(Read-AzJson @('vm','list-skus','--location',$Region,'--resource-type','virtualMachines','--all','--query','[].{sku:name,family:family,capabilities:capabilities,restrictions:restrictions}'))
    $matchingCount = 0
    $restrictedCount = 0
    $freeCount = 0
    foreach ($item in $items) {
        $cpu = @($item.capabilities | Where-Object name -eq 'vCPUs' | Select-Object -ExpandProperty value -First 1)
        $ram = @($item.capabilities | Where-Object name -eq 'MemoryGB' | Select-Object -ExpandProperty value -First 1)
        $arch = @($item.capabilities | Where-Object name -eq 'CpuArchitectureType' | Select-Object -ExpandProperty value -First 1)
        if ($cpu.Count -eq 0 -or $ram.Count -eq 0 -or -not $item.family) { continue }
        if ($arch.Count -gt 0 -and $arch[0] -notmatch '(?i)^x64$') { continue }
        $cpuCount = [int]$cpu[0]
        $ramGB = [double]::Parse([string]$ram[0], [Globalization.CultureInfo]::InvariantCulture)
        if ($cpuCount -ne 2 -or $ramGB -notin @(4,8)) { continue }
        $matchingCount++
        if ($item.restrictions -and @($item.restrictions).Count -gt 0) { $restrictedCount++; continue }
        $freeCount++
        [PSCustomObject]@{ Region=$Region; SKU=$item.sku; Family=$item.family; vCPU=$cpuCount; RAMGiB=$ramGB }
    }
    Write-Host ("{0}: totalSKUs={1}; matching={2}; restricted={3}; unrestricted={4}" -f $Region,$items.Count,$matchingCount,$restrictedCount,$freeCount)
}

Write-Host "`n--- Checking permitted regions, all x64 candidate VM families (2 vCPU, 4 or 8 GiB) ---"
$preferred = @('spaincentral','francecentral','germanywestcentral','italynorth','norwayeast','westeurope','northeurope','swedencentral','uksouth','polandcentral','eastus','eastus2')
if ($hasAllowedPolicy -and $allowed.Count -eq 0) { throw 'Visible allow-lists have no common region. Do not deploy.' }
if ($hasAllowedPolicy) { $probeRegions = @($preferred | Where-Object { $_ -in $allowed }) + @($allowed | Where-Object { $_ -notin $preferred }) }
else { $probeRegions = $preferred; Write-Warning 'Allow-list unavailable: policy approval is unverified.' }
$probeRegions = @($probeRegions | Select-Object -Unique -First $MaxRegions)
$candidates = @(foreach ($region in $probeRegions) {
    try { Get-Candidates $region }
    catch { Write-Warning ('SKU query failed for ' + $region + ': ' + $_.Exception.Message) }
})

if ($candidates.Count -eq 0) {
    Write-Warning 'No unrestricted candidate found in the probed regions. Do NOT deploy. Check totalSKUs, quotas, and regional availability.'
    foreach ($region in $probeRegions) {
        try {
            $usage = @(Read-AzJson @('vm','list-usage','--location',$region,'--query','[].{name:name.value,current:currentValue,limit:limit}'))
            $total = @($usage | Where-Object name -eq 'cores' | Select-Object -First 1)
            if ($total.Count) { Write-Host "$region regional cores: $($total[0].current)/$($total[0].limit)" }
            else { Write-Host "$region regional cores: unavailable" }
        } catch { Write-Warning "Quota query failed for $region" }
    }
    exit 0
}

$pairs = foreach ($group in ($candidates | Group-Object Region)) {
    $app = @($group.Group | Where-Object RAMGiB -eq 8 | Sort-Object @{Expression={if ($_.SKU -eq 'Standard_B2ms') {0} elseif ($_.SKU -match '^Standard_B') {1} else {2}}},SKU | Select-Object -First 1)
    $test = @($group.Group | Sort-Object @{Expression={if ($_.SKU -eq 'Standard_B2s') {0} elseif ($_.SKU -match '^Standard_B' -and $_.RAMGiB -eq 4) {1} elseif ($_.SKU -match '^Standard_B') {2} else {3}}}, RAMGiB, SKU | Select-Object -First 1)
    if ($app.Count -eq 0 -or $test.Count -eq 0) { continue }
    $rank = [array]::IndexOf($preferred, $group.Name)
    if ($rank -lt 0) { $rank = 100 }
    [PSCustomObject]@{ Region=$group.Name; App=$app[0].SKU; Test=$test[0].SKU; AppFamily=$app[0].Family; TestFamily=$test[0].Family; TestRAMGiB=$test[0].RAMGiB; Rank=$rank }
}

$shortlist = @($pairs | Sort-Object Rank,Region | Select-Object -First $MaxRegions)
if ($shortlist.Count -eq 0) { Write-Warning 'No region offers both required sizes. Do NOT deploy.'; exit 0 }

Write-Host "`n--- Candidate regions and remaining quota (need 4 regional vCPUs) ---"
$report = foreach ($pair in $shortlist) {
    $quota = 'UNKNOWN'
    $detail = 'Quota data missing or unavailable'
    try {
        $usage = @(Read-AzJson @('vm','list-usage','--location',$pair.Region,'--query','[].{name:name.value,current:currentValue,limit:limit}'))
        $total = @($usage | Where-Object name -eq 'cores' | Select-Object -First 1)
        $familyNeeds = @{}
        foreach ($family in @($pair.AppFamily,$pair.TestFamily)) {
            if (-not $familyNeeds.ContainsKey($family)) { $familyNeeds[$family] = 0 }
            $familyNeeds[$family] += 2
        }
        $parts = @()
        if ($total.Count -gt 0) {
            $free = [int]$total[0].limit - [int]$total[0].current
            $quota = if ($free -ge 4) {'OK'} else {'INSUFFICIENT'}
            $parts += "Regional=$free/4 needed"
        }
        foreach ($family in $familyNeeds.Keys) {
            $familyUsage = @($usage | Where-Object name -eq $family | Select-Object -First 1)
            if ($familyUsage.Count -eq 0) {
                if ($quota -eq 'OK') { $quota = 'UNKNOWN' }
                $parts += "$family=unknown"
            } else {
                $remaining = [int]$familyUsage[0].limit - [int]$familyUsage[0].current
                if ($remaining -lt $familyNeeds[$family]) { $quota = 'INSUFFICIENT' }
                $parts += "$family=$remaining/$($familyNeeds[$family]) needed"
            }
        }
        if ($parts.Count) { $detail = $parts -join '; ' }
    } catch { Write-Warning ('Quota read failed for ' + $pair.Region) }
    [PSCustomObject]@{Region=$pair.Region;App8GiB=$pair.App;Test=$pair.Test;TestRAMGiB=$pair.TestRAMGiB;Quota=$quota;Detail=$detail}
}
$report | Format-Table -AutoSize -Wrap
Write-Host 'An OK quota and listed SKU do not guarantee capacity or policy approval; validate the Terraform plan before deployment.'
Write-Host 'Read-only discovery complete. No Azure resources were created.'
