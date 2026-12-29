# Read-only configuration and aggregate runtime evidence for the three lab playbooks.
$ErrorActionPreference='Stop'
$rg='rg-soc-cloud-g3'
$law='law-soc-cloud-g3-00000000'
$root=(Resolve-Path (Join-Path $PSScriptRoot '../..')).Path
$state=[IO.File]::ReadAllText((Join-Path $root 'infrastructure/terraform/terraform.tfstate'))|ConvertFrom-Json
$groups=@($state.resources|Where-Object {$_.type -eq 'azurerm_resource_group' -and $_.name -eq 'lab'}|ForEach-Object {$_.instances})
if($groups.Count -ne 1 -or $groups[0].attributes.name -ne $rg){throw 'Wrong lab scope.'}
$rgId=[string]$groups[0].attributes.id
$sub=($rgId -split '/')[2]
$active=& az account show --query id -o tsv --only-show-errors
if($LASTEXITCODE -ne 0 -or $active -ne $sub){throw 'Wrong subscription.'}
$workspaceId="$rgId/providers/Microsoft.OperationalInsights/workspaces/$law"
$keys=@('notify','ticket','containment')
$status=@(foreach($key in $keys){
  $id="$rgId/providers/Microsoft.Logic/workflows/la-soc-cloud-g3-$key"
  $raw=& az monitor diagnostic-settings list --resource $id -o json --only-show-errors
  if($LASTEXITCODE -ne 0){throw "Cannot inspect $key diagnostics."}
  $result=($raw -join "`n")|ConvertFrom-Json
  $items=if($result.PSObject.Properties.Name -contains 'value'){@($result.value)}else{@($result)}
  $matching=@($items|Where-Object {$_.name -eq "diag-soc-cloud-g3-v2-$key" -and $_.workspaceId -eq $workspaceId -and @($_.logs|Where-Object {$_.category -eq 'WorkflowRuntime' -and $_.enabled -eq $true}).Count -eq 1})
  [pscustomobject]@{Playbook=$key;Diagnostic=if($matching.Count -eq 1){'PASS'}else{' NOT VERIFIED'}}
})
$status|Format-Table -AutoSize
Write-Host "Verified diagnostics: $(@($status|Where-Object {$_.Diagnostic -eq 'PASS'}).Count)/3"
$workspace=& az monitor log-analytics workspace show -g $rg -n $law --query customerId -o tsv --only-show-errors
if($LASTEXITCODE -ne 0 -or $workspace -notmatch '^[a-f0-9-]{36}$'){throw 'Workspace unavailable.'}
$token=& az account get-access-token --resource 'https://api.loganalytics.io' --query accessToken -o tsv --only-show-errors
if($LASTEXITCODE -ne 0 -or -not $token){throw 'Query token unavailable.'}
$scope=$rgId.ToLowerInvariant()
$q=@"
AzureDiagnostics
| where TimeGenerated > ago(24h)
| where ResourceProvider =~ 'MICROSOFT.LOGIC' and Category =~ 'WorkflowRuntime'
| extend rid=tolower(_ResourceId)
| where rid in ('$scope/providers/microsoft.logic/workflows/la-soc-cloud-g3-notify','$scope/providers/microsoft.logic/workflows/la-soc-cloud-g3-ticket','$scope/providers/microsoft.logic/workflows/la-soc-cloud-g3-containment')
| extend Playbook=extract('la-soc-cloud-g3-(notify|ticket|containment)$',1,rid)
| summarize Events=count(), Last=max(TimeGenerated) by Playbook, OperationName
| order by Playbook asc, OperationName asc
"@
try{
  $r=Invoke-RestMethod -Uri "https://api.loganalytics.azure.com/v1/workspaces/$workspace/query" -Headers @{Authorization="Bearer $token"} -Method Post -ContentType 'application/json' -Body (@{query=$q;timespan='PT24H'}|ConvertTo-Json -Compress) -TimeoutSec 40
  $rows=@(foreach($t in $r.tables){foreach($row in $t.rows){[pscustomobject]@{Playbook=$row[0];Operation=$row[1];Events=$row[2];Last=$row[3]}}})
  if($rows.Count){$rows|Format-Table -AutoSize}else{Write-Host 'No matching runtime events. Ingestion not validated.'}
  $seen=@($rows|Select-Object -ExpandProperty Playbook -Unique)
  Write-Host "Playbooks with observed runtime records: $($seen.Count)/3 (not proof of successful runs)."
}finally{Remove-Variable token -ErrorAction SilentlyContinue}
Write-Host 'Read-only check complete; no raw event payload or credentials displayed.'
