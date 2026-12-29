param([Parameter(Mandatory=$true)][ValidatePattern('^[a-f0-9]{10}$')][string]$RunId)
# Read-only ARM configuration and independent aggregate ingestion checks.
$ErrorActionPreference='Stop'
$rg='rg-soc-cloud-g3';$vm='vm-win-soc-cloud-g3';$law='law-soc-cloud-g3-00000000'
$root=(Resolve-Path (Join-Path $PSScriptRoot '../..')).Path
$state=[IO.File]::ReadAllText((Join-Path $root 'infrastructure/terraform/terraform.tfstate'))|ConvertFrom-Json
$g=@($state.resources|Where-Object {$_.type -eq 'azurerm_resource_group' -and $_.name -eq 'lab'}|ForEach-Object {$_.instances})
if($g.Count -ne 1 -or $g[0].attributes.name -ne $rg){throw 'Wrong lab state.'}
$sub=($g[0].attributes.id -split '/')[2]
$active=& az account show --query id -o tsv --only-show-errors
if($LASTEXITCODE -ne 0 -or $active -ne $sub){throw 'Wrong subscription.'}
$base=$g[0].attributes.id
$vmId="$base/providers/Microsoft.Compute/virtualMachines/$vm"
$dcrId="$base/providers/Microsoft.Insights/dataCollectionRules/dcr-win-soc-cloud-g3-v2"
$lawId="$base/providers/Microsoft.OperationalInsights/workspaces/$law"
function Read-Arm([string]$id,[string]$version){
  $raw=& az rest --method get --url "https://management.azure.com${id}?api-version=$version" -o json --only-show-errors
  if($LASTEXITCODE -ne 0 -or -not $raw){throw 'ARM read failed.'}
  ($raw -join "`n")|ConvertFrom-Json
}
Write-Host '--- Live DCR configuration ---'
$d=Read-Arm $dcrId '2023-03-11'
$a=Read-Arm "$vmId/providers/Microsoft.Insights/dataCollectionRuleAssociations/dcra-win-soc-cloud-g3-v2" '2022-06-01'
[pscustomobject]@{
  DcrState=$d.properties.provisioningState
  AssociationMatches=($a.properties.dataCollectionRuleId -ieq $dcrId)
  WorkspaceMatches=($d.properties.destinations.logAnalytics.workspaceResourceId -icontains $lawId)
  EventStream=($d.properties.dataFlows.streams -contains 'Microsoft-Event')
  IdentityType=(Read-Arm $vmId '2024-03-01').identity.type
}|Format-List
$d.properties.dataSources.windowsEventLogs|ForEach-Object {$_.xPathQueries}|ForEach-Object {Write-Host "XPath: $_"}
$workspace=& az monitor log-analytics workspace show -g $rg -n $law --query customerId -o tsv --only-show-errors
if($LASTEXITCODE -ne 0 -or $workspace -notmatch '^[a-f0-9-]{36}$'){throw 'Workspace unavailable.'}
$token=& az account get-access-token --resource 'https://api.loganalytics.io' --query accessToken -o tsv --only-show-errors
if($LASTEXITCODE -ne 0 -or -not $token){throw 'Query token unavailable.'}
function Show-Aggregate([string]$label,[string]$query){
  Write-Host "--- $label ---"
  try{
    $r=Invoke-RestMethod -Uri "https://api.loganalytics.azure.com/v1/workspaces/$workspace/query" -Headers @{Authorization="Bearer $token"} -Method Post -ContentType 'application/json' -Body (@{query=$query;timespan='PT4H'}|ConvertTo-Json -Compress) -TimeoutSec 40
    $rows=@(foreach($t in $r.tables){foreach($row in $t.rows){$obj=[ordered]@{};for($i=0;$i -lt $t.columns.Count;$i++){$obj[$t.columns[$i].name]=$row[$i]};[pscustomobject]$obj}})
    if($rows.Count){$rows|Format-Table -AutoSize}else{Write-Host 'No rows.'}
  }catch{Write-Warning 'Query unavailable (table, access or API error); not evidence of zero events.'}
}
try{
  Show-Aggregate 'Heartbeat' @"
Heartbeat
| where TimeGenerated > ago(4h)
| where Computer =~ 'soc-win' or Computer startswith 'soc-win.' or _ResourceId =~ '$vmId'
| extend Scope=case(_ResourceId =~ '$vmId','Exact VM',isempty(_ResourceId),'Missing ID','Different ID')
| summarize Events=count(), Last=max(TimeGenerated) by Computer, Category, Scope
"@
  Show-Aggregate 'Event (all channels; marker counts only)' @"
Event
| where TimeGenerated > ago(4h)
| where Computer =~ 'soc-win' or Computer startswith 'soc-win.' or _ResourceId =~ '$vmId'
| extend Scope=case(_ResourceId =~ '$vmId','Exact VM',isempty(_ResourceId),'Missing ID','Different ID')
| extend d=strcat(tostring(column_ifexists('RenderedDescription','')), tostring(column_ifexists('EventData','')), tostring(column_ifexists('ParameterXml','')))
| summarize Events=count(), MarkerEvents=countif(d contains 'socg3fail-$RunId' or d contains 'SOCG3-WIN-V2-PROBE-$RunId'), Last=max(TimeGenerated) by Computer, EventLog, EventID, Scope
| order by Events desc
| take 25
"@
  Show-Aggregate 'SecurityEvent (secondary check only)' @"
SecurityEvent
| where TimeGenerated > ago(4h)
| where Computer =~ 'soc-win' or Computer startswith 'soc-win.' or _ResourceId =~ '$vmId'
| where EventID == 4625
| summarize Events=count(), MarkerEvents=countif(tostring(column_ifexists('TargetUserName','')) contains 'socg3fail-$RunId'), Last=max(TimeGenerated) by Computer, EventID
"@
}finally{Remove-Variable token -ErrorAction SilentlyContinue}
Write-Host 'Read-only check. No Azure resources modified.'
