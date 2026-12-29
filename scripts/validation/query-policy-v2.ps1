# Verify the exact lab assignments and their latest Azure Policy evaluation.
# Read only. A missing state is NOT a compliant state.
$ErrorActionPreference='Stop'
$root=(Resolve-Path (Join-Path $PSScriptRoot '../..')).Path
$state=[IO.File]::ReadAllText((Join-Path $root 'infrastructure/terraform/terraform.tfstate'))|ConvertFrom-Json
$rg=@($state.resources|Where-Object {$_.type -eq 'azurerm_resource_group' -and $_.name -eq 'lab'}|ForEach-Object {$_.instances}|Where-Object {$_.attributes.name -eq 'rg-soc-cloud-g3'})
if($rg.Count -ne 1){throw 'Cannot identify lab scope.'}
$rgId=[string]$rg[0].attributes.id
$active=& az account show --query id -o tsv --only-show-errors
if($LASTEXITCODE -ne 0 -or ([string]$active).Trim() -ne ($rgId -split '/')[2]){throw 'Wrong subscription.'}
$policies=[ordered]@{
    'audit-v2-blob-public'='4fa4b6c0-31ca-4c0d-b10d-24b96f62a751'
    'audit-v2-shared-key'='8c6a50c6-9ffd-4ae7-986f-5fa6111f9a54'
    'audit-v2-storage-tls'='404c3081-a854-4457-ae30-26a93ef643f9'
}
$storageId="$rgId/providers/Microsoft.Storage/storageAccounts/stsoccloudg300000000"
$rows=@(foreach($name in $policies.Keys){
    $id="$rgId/providers/Microsoft.Authorization/policyAssignments/$name"
    $raw=& az rest --method get --url "https://management.azure.com${id}?api-version=2022-06-01" -o json --only-show-errors
    if($LASTEXITCODE -ne 0){throw "Cannot read assignment $name."}
    $a=($raw -join "`n")|ConvertFrom-Json
    $p=$a.properties
    if($a.id -ne $id -or $p.scope -ne $rgId -or $p.policyDefinitionId -ne "/providers/Microsoft.Authorization/policyDefinitions/$($policies[$name])" -or $p.parameters.effect.value -ne 'Audit' -or ($p.enforcementMode -and $p.enforcementMode -ne 'Default')){
        throw "Unexpected live assignment configuration: $name. Review manually."
    }
    $raw=& az policy state list --resource-group rg-soc-cloud-g3 --filter "PolicyAssignmentId eq '$id'" -o json --only-show-errors
    if($LASTEXITCODE -ne 0){throw "Cannot query compliance for $name."}
    $parsed=($raw -join "`n")|ConvertFrom-Json
    $items=if($parsed.PSObject.Properties.Name -contains 'value'){@($parsed.value)}else{@($parsed)}
    $match=@($items|Where-Object {$_ -and $_.resourceId -eq $storageId -and $_.policyAssignmentId -eq $id}|Sort-Object timestamp -Descending)
    $result='Pending'
    $checked=$null
    if($match.Count -gt 0){
        $result=[string]$match[0].complianceState
        if(-not $result){$result='Unknown'}
        $checked=$match[0].timestamp
    }
    [pscustomobject]@{Policy=$name;Assignment='PASS';Effect='Audit';Compliance=$result;EvaluatedUTC=$checked}
})
$rows|Format-Table -AutoSize
$compliant=@($rows|Where-Object {$_.Compliance -eq 'Compliant'}).Count
Write-Host "Verified Audit assignments: $($rows.Count)/3; storage evaluations Compliant: $compliant/3."
if($compliant -ne 3){Write-Host 'Review pending or noncompliant states; no compliance success inferred.'}
Write-Host 'Read-only check complete. No resources or policies modified.'
