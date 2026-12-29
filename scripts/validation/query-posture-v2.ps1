param([switch]$ResolveTitles)
# Summarize actual noncompliant policy states in the lab only; no remediation.
$ErrorActionPreference='Stop'
$root=(Resolve-Path (Join-Path $PSScriptRoot '../..')).Path
$state=[IO.File]::ReadAllText((Join-Path $root 'infrastructure/terraform/terraform.tfstate'))|ConvertFrom-Json
$rg=@($state.resources|Where-Object {$_.type -eq 'azurerm_resource_group' -and $_.name -eq 'lab'}|ForEach-Object {$_.instances}|Where-Object {$_.attributes.name -eq 'rg-soc-cloud-g3'})
if($rg.Count -ne 1){throw 'Cannot identify lab scope.'}
$rgId=[string]$rg[0].attributes.id
$active=& az account show --query id -o tsv --only-show-errors
if($LASTEXITCODE -ne 0 -or ([string]$active).Trim() -ne ($rgId -split '/')[2]){throw 'Wrong subscription.'}
$raw=& az policy state list --resource-group rg-soc-cloud-g3 --filter "ComplianceState eq 'NonCompliant'" -o json --only-show-errors
if($LASTEXITCODE -ne 0){throw 'Cannot obtain compliance records.'}
$parsed=ConvertFrom-Json -InputObject ($raw -join "`n")
$rows=@($parsed|Where-Object {$_ -and $_.resourceId -like "$rgId/*" -and $_.complianceState -eq 'NonCompliant'})
Write-Host "Noncompliant policy-state records inside lab: $($rows.Count)"
if(-not $rows.Count){Write-Host 'No records returned. This does not prove the lab is fully compliant.';return}
$titles=@{}
if($ResolveTitles){
    $defs=& az policy definition list --query '[].{Name:name,Title:displayName}' -o json --only-show-errors
    if($LASTEXITCODE -eq 0 -and $defs){
        foreach($def in (($defs -join "`n")|ConvertFrom-Json)){
            if($def.Name -and $def.Title){$titles[[string]$def.Name]=[string]$def.Title}
        }
    }else{Write-Warning 'Policy title inventory unavailable.'}
}
$rows|Group-Object policyDefinitionName|ForEach-Object{
    $records=$_.Group
    [pscustomobject]@{
        Policy=if($records[0].policyDefinitionAction){$records[0].policyDefinitionAction}else{'Unknown'}
        Definition=$_.Name
        Title=if($titles.ContainsKey($_.Name)){$titles[$_.Name]}else{"Not resolved"}
        Resources=@($records.resourceId|Sort-Object -Unique).Count
        ResourceTypes=($records.resourceType|Sort-Object -Unique)-join ', '
    }
}|Sort-Object Resources -Descending|Format-Table -AutoSize -Wrap
Write-Host 'Counts are policy states; a resource may fail multiple policies. No remediation applied.'
