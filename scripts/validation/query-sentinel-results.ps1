# Read-only: query actual Sentinel alert and incident tables; save non-published CSV evidence.
param([int]$Hours=3)
$ErrorActionPreference='Stop'
if($Hours -lt 1 -or $Hours -gt 12){throw 'Hours must be 1..12.'}
$root=Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
$dir=Join-Path $root 'results/raw';New-Item -ItemType Directory -Path $dir -Force|Out-Null
$workspace=(& az monitor log-analytics workspace list -g rg-soc-cloud-g3 --query '[0].customerId' -o tsv)
if($LASTEXITCODE -ne 0 -or $workspace -notmatch '^[a-f0-9-]{36}$'){throw 'Lab workspace ID unavailable.'}
$token=& az account get-access-token --resource 'https://api.loganalytics.io' --query accessToken -o tsv
if($LASTEXITCODE -ne 0 -or -not $token){throw 'Query token unavailable.'}
$headers=@{Authorization="Bearer $token"}
$queries=[ordered]@{
  Alerts='SecurityAlert | where AlertName startswith "SOC-G3 R" | summarize arg_max(TimeGenerated, *) by SystemAlertId | extend Rule=extract(@"SOC-G3 (R\d\d)",1,AlertName) | project Rule, TimeGenerated, AlertName, AlertSeverity, StartTime, EndTime, SystemAlertId | order by TimeGenerated desc'
  Incidents='SecurityIncident | summarize arg_max(TimeGenerated, *) by IncidentNumber | where Title startswith "SOC-G3 R" | extend Rule=extract(@"SOC-G3 (R\d\d)",1,Title) | project Rule, IncidentNumber, Title, Severity, Status, CreatedTime, AlertIds | order by CreatedTime desc'
}
try{
  foreach($entry in $queries.GetEnumerator()){
    Write-Host "`n--- $($entry.Key) (actual workspace) ---"
    try{
      $body=@{query=[string]$entry.Value;timespan="PT${Hours}H"}|ConvertTo-Json -Compress
      $r=Invoke-RestMethod -Uri "https://api.loganalytics.azure.com/v1/workspaces/$workspace/query" -Headers $headers -Method Post -ContentType 'application/json' -Body $body -TimeoutSec 45
      $records=@(foreach($table in $r.tables){foreach($row in $table.rows){$obj=[ordered]@{};for($i=0;$i -lt $table.columns.Count;$i++){$obj[$table.columns[$i].name]=$row[$i]};[pscustomobject]$obj}})
      if($records.Count -eq 0){Write-Host 'No matching records yet. Not a passing test.';continue}
      $records|Export-Csv -LiteralPath (Join-Path $dir ($entry.Key.ToLowerInvariant()+'-actual.csv')) -NoTypeInformation -Encoding UTF8
      if($entry.Key -eq 'Alerts'){$records|Select-Object Rule,AlertSeverity,TimeGenerated|Format-Table -AutoSize}
      else{$records|Select-Object Rule,IncidentNumber,Severity,Status,CreatedTime|Format-Table -AutoSize}
      Write-Host "$($records.Count) actual $($entry.Key); distinct rule IDs: $(@($records.Rule|Where-Object {$_}|Sort-Object -Unique).Count)"
    }catch{Write-Warning "$($entry.Key) query unavailable: $($_.Exception.Message)"}
  }
}finally{Remove-Variable token,headers -ErrorAction SilentlyContinue}
