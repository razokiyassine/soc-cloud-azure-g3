# Read-only inventory for posture and policy. No provider registration, paid plan or policy assignment.
$ErrorActionPreference='Stop'
$root=(Resolve-Path (Join-Path $PSScriptRoot '../..')).Path
$state=[IO.File]::ReadAllText((Join-Path $root 'infrastructure/terraform/terraform.tfstate'))|ConvertFrom-Json
$rg=@($state.resources|Where-Object {$_.type -eq 'azurerm_resource_group' -and $_.name -eq 'lab'}|ForEach-Object {$_.instances}|Where-Object {$_.attributes.name -eq 'rg-soc-cloud-g3'})
if($rg.Count -ne 1){throw 'Cannot identify lab scope.'}
$rgId=[string]$rg[0].attributes.id
$active=& az account show --query id -o tsv --only-show-errors
if($LASTEXITCODE -ne 0 -or ([string]$active).Trim() -ne ($rgId -split '/')[2]){throw 'Wrong subscription.'}
Write-Host 'Lab subscription verified.'
Write-Host "`n--- Providers ---"
foreach($p in @('Microsoft.Security','Microsoft.PolicyInsights','Microsoft.Authorization')){
    $status=& az provider show -n $p --query registrationState -o tsv --only-show-errors
    if($LASTEXITCODE -ne 0){Write-Warning "Cannot inspect $p"}else{Write-Host "${p}: $status"}
}
Write-Host "`n--- Defender for Cloud pricing configuration (subscription; no changes) ---"
$subscription=($rgId -split '/')[2]
$plans=& az rest --method get --url "https://management.azure.com/subscriptions/$subscription/providers/Microsoft.Security/pricings?api-version=2024-01-01" -o json --only-show-errors
if($LASTEXITCODE -eq 0){
    $parsed=($plans -join "`n")|ConvertFrom-Json
    $rows=@($parsed.value|Where-Object {$_})
    if(-not $rows.Count){Write-Warning 'No pricing entries returned; cannot confirm paid-plan status.'}
    else{
        $rows|Select-Object @{n='Plan';e={$_.name}},@{n='Tier';e={$_.properties.pricingTier}},@{n='SubPlan';e={$_.properties.subPlan}},@{n='TrialRemaining';e={$_.properties.freeTrialRemainingTime}}|Format-Table -AutoSize
        Write-Host "Subscription plan entries read: $($rows.Count)"
        Write-Host "Standard tier entries: $(@($rows|Where-Object {$_.properties.pricingTier -eq 'Standard'}).Count)"
    }
}else{Write-Warning 'Pricing inventory unavailable. Do not activate any paid plan.'}
Write-Host "`n--- Defender Secure Score (subscription; read-only) ---"
$scoreRaw=& az rest --method get --url "https://management.azure.com/subscriptions/$subscription/providers/Microsoft.Security/secureScores?api-version=2020-01-01" -o json --only-show-errors
if($LASTEXITCODE -ne 0){Write-Warning 'Secure Score API unavailable.'}
else{
    $score=($scoreRaw -join "`n")|ConvertFrom-Json
    $scores=@($score.value|Where-Object {$_})
    if(-not $scores.Count){Write-Host 'No score entries returned. Posture not yet evaluated.'}
    else{
        $scores|Select-Object @{n='Initiative';e={$_.properties.displayName}},@{n='Current';e={$_.properties.score.current}},@{n='Maximum';e={$_.properties.score.max}},@{n='Percentage';e={if($_.properties.score.max -gt 0 -and $null -ne $_.properties.score.percentage){[math]::Round(100*$_.properties.score.percentage,2)}else{'N/A'}}}|Format-Table -AutoSize
        if(-not @($scores|Where-Object {$_.properties.score.max -gt 0}).Count){Write-Host 'No measurable score yet. Not proof of healthy resources.'}
    }
}
Write-Host "`n--- Candidate built-in policies (no assignments) ---"
$defs=& az policy definition list --query "[?policyType=='BuiltIn' && (displayName=='Storage accounts should prevent shared key access' || displayName=='Secure transfer to storage accounts should be enabled' || displayName=='Key vaults should have purge protection enabled' || displayName=='Storage account public access should be disallowed')].{Name:displayName,Effects:parameters.effect.allowedValues,DefaultEffect:parameters.effect.defaultValue}" -o json --only-show-errors
if($LASTEXITCODE -ne 0){Write-Warning 'Policy definition inventory unavailable.'}else{
    $parsed=($defs -join "`n")|ConvertFrom-Json
    @($parsed|Where-Object {$_})|Select-Object Name,@{n='Effects';e={$_.Effects -join ', '}},DefaultEffect|Format-Table -AutoSize -Wrap
}
Write-Host "`n--- Existing Policy assignments at lab scope (names only) ---"
$assign=& az policy assignment list --scope $rgId -o json --only-show-errors
if($LASTEXITCODE -ne 0){Write-Warning 'Policy assignment inventory unavailable.'}else{
    $parsed=($assign -join "`n")|ConvertFrom-Json
    $items=if($parsed.PSObject.Properties.Name -contains 'value'){@($parsed.value|Where-Object {$_})}else{@($parsed|Where-Object {$_})}
    Write-Host "Assignments returned: $(@($items|Where-Object {$_}).Count)"
    $items|Select-Object @{n='Name';e={if($_.displayName){$_.displayName}else{$_.properties.displayName}}},@{n='Enforcement';e={if($_.enforcementMode){$_.enforcementMode}else{$_.properties.enforcementMode}}}|Format-Table -AutoSize -Wrap
}
Write-Host 'Read-only preflight complete. No policy, Defender plan, provider or cloud resource changed.'
