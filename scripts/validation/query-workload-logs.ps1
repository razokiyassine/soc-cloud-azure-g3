# Read-only query for actually received workload metadata. No secrets printed.
$ErrorActionPreference='Stop'
$workspace=(& az monitor log-analytics workspace list -g rg-soc-cloud-g3 --query '[0].customerId' -o tsv)
if($LASTEXITCODE -ne 0 -or $workspace -notmatch '^[a-f0-9-]{36}$'){throw 'Lab workspace ID unavailable.'}
$token=& az account get-access-token --resource 'https://api.loganalytics.io' --query accessToken -o tsv
if($LASTEXITCODE -ne 0 -or -not $token){throw 'Cannot obtain query token.'}
$headers=@{Authorization="Bearer $token"}
$query=@'
Syslog
| where TimeGenerated > ago(2h)
| where Computer =~ "soc-app"
| where SyslogMessage contains "event_source"
| extend d=parse_json(extract(@"(\{.*\})", 1, SyslogMessage))
| extend Source=tostring(d.event_source), Event=tostring(d.event)
| where Source in ("k3s-audit","postgres","soc-web")
| summarize Events=count(), Last=max(TimeGenerated) by Source, Event
| order by Source asc, Event asc
'@
try {
    $r=Invoke-RestMethod -Uri "https://api.loganalytics.azure.com/v1/workspaces/$workspace/query" -Headers $headers -Method Post -ContentType 'application/json' -Body (@{query=$query;timespan='PT2H'}|ConvertTo-Json -Compress) -TimeoutSec 45
    $result=@(foreach($table in $r.tables){foreach($row in $table.rows){$obj=[ordered]@{};for($i=0;$i -lt $table.columns.Count;$i++){$obj[$table.columns[$i].name]=$row[$i]};[pscustomobject]$obj}})
    if($result.Count -gt 0){$result|Format-Table -AutoSize -Wrap}else{Write-Host 'No matching workload events yet. Not a passing ingestion test.'}
} finally {Remove-Variable token,headers -ErrorAction SilentlyContinue}
