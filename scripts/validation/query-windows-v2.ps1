param([Parameter(Mandatory=$true)][ValidatePattern('^[a-f0-9]{10}$')][string]$RunId)
# Read-only aggregate evidence, only synthetic markers; no event messages or credentials displayed.
$ErrorActionPreference='Stop'
$rg='rg-soc-cloud-g3';$vm='vm-win-soc-cloud-g3';$law='law-soc-cloud-g3-00000000'
$root=(Resolve-Path (Join-Path $PSScriptRoot '../..')).Path
$state=[IO.File]::ReadAllText((Join-Path $root 'infrastructure/terraform/terraform.tfstate'))|ConvertFrom-Json
$g=@($state.resources|Where-Object {$_.type -eq 'azurerm_resource_group' -and $_.name -eq 'lab'}|ForEach-Object {$_.instances})
if($g.Count -ne 1 -or $g[0].attributes.name -ne $rg){throw 'Wrong lab state.'}
$sub=($g[0].attributes.id -split '/')[2]
$active=& az account show --query id -o tsv --only-show-errors
if($LASTEXITCODE -ne 0 -or $active -ne $sub){throw 'Wrong subscription.'}
$vmId="$($g[0].attributes.id)/providers/Microsoft.Compute/virtualMachines/$vm"
$workspace=& az monitor log-analytics workspace show -g $rg -n $law --query customerId -o tsv --only-show-errors
if($LASTEXITCODE -ne 0 -or $workspace -notmatch '^[a-f0-9-]{36}$'){throw 'Workspace unavailable.'}
$token=& az account get-access-token --resource 'https://api.loganalytics.io' --query accessToken -o tsv --only-show-errors
if($LASTEXITCODE -ne 0 -or -not $token){throw 'Query token unavailable.'}
$q=@"
Event
| where TimeGenerated > ago(4h) and _ResourceId =~ '$vmId'
| where (EventLog =~ 'Security' and EventID == 4625) or (EventLog =~ 'Microsoft-Windows-Sysmon/Operational' and EventID == 1)
| extend d=strcat(tostring(column_ifexists('RenderedDescription','')), tostring(column_ifexists('EventData','')), tostring(column_ifexists('ParameterXml','')))
| where (EventID==4625 and d contains 'socg3fail-$RunId') or (EventID==1 and d contains 'SOCG3-WIN-V2-PROBE-$RunId')
| summarize Events=count(), Last=max(TimeGenerated) by Computer, EventLog, EventID
"@
try{
  $r=Invoke-RestMethod -Uri "https://api.loganalytics.azure.com/v1/workspaces/$workspace/query" -Headers @{Authorization="Bearer $token"} -Method Post -ContentType 'application/json' -Body (@{query=$q;timespan='PT4H'}|ConvertTo-Json -Compress) -TimeoutSec 40
  $rows=@(foreach($t in $r.tables){foreach($row in $t.rows){[pscustomobject]@{Computer=$row[0];EventLog=$row[1];EventID=$row[2];Events=$row[3];Last=$row[4]}}})
  if($rows.Count){$rows|Format-Table -AutoSize}else{Write-Host 'No matching synthetic Windows events yet.'}
  $seen=@($rows|Select-Object -ExpandProperty EventID -Unique)
  Write-Host "Observed event classes: $($seen.Count)/2. Detection rule validation still pending."
}finally{Remove-Variable token -ErrorAction SilentlyContinue}
