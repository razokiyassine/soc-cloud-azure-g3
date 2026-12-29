# Read-only aggregate evidence; never output raw audit lines.
$ErrorActionPreference='Stop'
$workspace=& az monitor log-analytics workspace show -g rg-soc-cloud-g3 -n law-soc-cloud-g3-00000000 --query customerId -o tsv --only-show-errors
if($LASTEXITCODE -ne 0 -or $workspace -notmatch '^[a-f0-9-]{36}$'){throw 'Workspace unavailable.'}
$token=& az account get-access-token --resource 'https://api.loganalytics.io' --query accessToken -o tsv --only-show-errors
if($LASTEXITCODE -ne 0 -or -not $token){throw 'Query token unavailable.'}
$q=@"
Syslog
| where TimeGenerated > ago(2h) and Computer =~ 'soc-test' and Facility =~ 'local0'
| where SyslogMessage contains 'linux-audit-v2'
| extend d=parse_json(extract(@"(\{.*\})",1,SyslogMessage))
| where tostring(d.event_source) == 'linux-audit-v2' and tostring(d.key) in ('socg3_v2_exec','socg3_v2_file')
| extend AuditId=strcat(tostring(d.audit_time),':',tostring(d.audit_serial)), Key=tostring(d.key), Success=tostring(d.success)
| where isnotempty(tostring(d.audit_serial))
| summarize arg_max(TimeGenerated,*) by Computer, AuditId, Key
| summarize Events=count(), Last=max(TimeGenerated) by Computer, Key, Success
"@
try{
  $r=Invoke-RestMethod -Uri "https://api.loganalytics.azure.com/v1/workspaces/$workspace/query" -Headers @{Authorization="Bearer $token"} -Method Post -ContentType 'application/json' -Body (@{query=$q;timespan='PT2H'}|ConvertTo-Json -Compress) -TimeoutSec 40
  $rows=@(foreach($t in $r.tables){foreach($row in $t.rows){[pscustomobject]@{Computer=$row[0];Key=$row[1];Success=$row[2];Events=$row[3];Last=$row[4]}}})
  if($rows.Count){$rows|Format-Table -AutoSize}else{Write-Host 'No endpoint audit records ingested yet.'}
  $ok=@($rows|Where-Object {$_.Success -eq 'yes' -and $_.Events -gt 0}|Select-Object -ExpandProperty Key -Unique)
  Write-Host "Successful endpoint audit event classes: $($ok.Count)/2; Sentinel alert validation pending."
}finally{Remove-Variable token -ErrorAction SilentlyContinue}