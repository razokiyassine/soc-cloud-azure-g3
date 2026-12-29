# Aggregate actual APP source evidence and native TI indicator status, no mutation.
$ErrorActionPreference='Stop'
$root=(Resolve-Path (Join-Path $PSScriptRoot '../..')).Path
$state=[IO.File]::ReadAllText((Join-Path $root 'infrastructure/terraform/terraform.tfstate'))|ConvertFrom-Json
$g=@($state.resources|Where-Object {$_.type -eq 'azurerm_resource_group' -and $_.name -eq 'lab'}|ForEach-Object {$_.instances})
if($g.Count -ne 1 -or $g[0].attributes.name -ne 'rg-soc-cloud-g3'){throw 'Wrong lab state.'}
$sub=($g[0].attributes.id -split '/')[2]
$active=& az account show --query id -o tsv --only-show-errors
if($LASTEXITCODE -ne 0 -or $active -ne $sub){throw 'Wrong subscription.'}
$workspace=& az monitor log-analytics workspace show -g rg-soc-cloud-g3 -n law-soc-cloud-g3-00000000 --query customerId -o tsv --only-show-errors
if($LASTEXITCODE -ne 0 -or $workspace -notmatch '^[a-f0-9-]{36}$'){throw 'Workspace unavailable.'}
$token=& az account get-access-token --resource 'https://api.loganalytics.io' --query accessToken -o tsv --only-show-errors
if($LASTEXITCODE -ne 0 -or -not $token){throw 'Query token unavailable.'}
function Show-Query([string]$label,[string]$query,[string]$span){
  Write-Host "--- $label ---"
  try{
    $r=Invoke-RestMethod -Uri "https://api.loganalytics.azure.com/v1/workspaces/$workspace/query" -Headers @{Authorization="Bearer $token"} -Method Post -ContentType 'application/json' -Body (@{query=$query;timespan=$span}|ConvertTo-Json -Compress) -TimeoutSec 40
    $rows=@(foreach($t in $r.tables){foreach($row in $t.rows){$obj=[ordered]@{};for($i=0;$i -lt $t.columns.Count;$i++){$obj[$t.columns[$i].name]=$row[$i]};[pscustomobject]$obj}})
    if($rows.Count){$rows|Format-Table -AutoSize}else{Write-Host 'No matching rows.'}
  }catch{Write-Warning 'Query unavailable: table, access or API error. Not evidence of zero rows.'}
}
try{
  $app=@'
Syslog
| where TimeGenerated > ago(30m)
| where Computer =~ "soc-app"
| where SyslogMessage contains "event_source"
| extend d=parse_json(extract(@"(\{.*\})",1,SyslogMessage))
| where tostring(d.event_source) == "soc-web" and tostring(d.event) == "http_not_found"
| extend IP=tostring(d.source_ip), Scope=case(_ResourceId endswith "/resourceGroups/rg-soc-cloud-g3/providers/Microsoft.Compute/virtualMachines/vm-app-soc-cloud-g3","Exact APP",isempty(_ResourceId),"Missing ID","Different ID")
| extend Source=case(IP startswith "10.42.",IP,IP startswith "127.","Loopback",isempty(IP),"Missing","Other (masked)")
| summarize Events=count(), Last=max(TimeGenerated) by Source, Computer, Scope
'@
  Show-Query 'APP HTTP 404 sources (TEST expected 10.42.20.4)' $app 'PT30M'
  $ti=@'
ThreatIntelIndicators
| where TimeGenerated > ago(2d)
| summarize arg_max(TimeGenerated, *) by Id
| where ObservableValue == "10.42.20.4"
| extend LabTag=Tags contains "socg3-v2-lab", LabLabel=tostring(Data.labels) contains "socg3-v2-lab", LabName=tostring(Data.name) == "SOC-G3-V2-LAB-IOC"
| where LabName or LabTag
| project ObservableKey, ObservableValue, LabTag, LabLabel, LabName, IsActive, IsDeleted, Revoked, ValidFrom, ValidUntil, TimeGenerated
'@
  Show-Query 'Native synthetic indicator in ThreatIntelIndicators' $ti 'P2D'
}finally{Remove-Variable token -ErrorAction SilentlyContinue}
Write-Host 'Read-only. No indicators, rules or resources changed.'
