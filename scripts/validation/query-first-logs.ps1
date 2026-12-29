# Query actual workspace data; read-only. Access token stays in memory and is never printed.
$ErrorActionPreference='Stop'
$workspace=& az monitor log-analytics workspace list -g rg-soc-cloud-g3 --query '[0].customerId' -o tsv
if($LASTEXITCODE -ne 0 -or $workspace -notmatch '^[a-f0-9-]{36}$'){throw 'Lab Log Analytics workspace ID unavailable.'}
$token=& az account get-access-token --resource 'https://api.loganalytics.io' --query accessToken -o tsv
if($LASTEXITCODE -ne 0 -or -not $token){throw 'Could not obtain workspace query token.'}
$headers=@{Authorization="Bearer $token"}
try {
  $queries=[ordered]@{
    Heartbeat='Heartbeat | where TimeGenerated > ago(2h) | summarize Events=count(), Last=max(TimeGenerated) by Computer | order by Computer asc'
    'Syslog markers'='Syslog | where TimeGenerated > ago(2h) | where SyslogMessage contains "SOC-LAB-" | project TimeGenerated, Computer, Facility, SyslogMessage | order by TimeGenerated desc | take 20'
    'Azure Activity'='AzureActivity | where TimeGenerated > ago(2h) | where ResourceGroup =~ "rg-soc-cloud-g3" | summarize Events=count() by OperationNameValue | take 20'
  }
  foreach($q in $queries.GetEnumerator()) {
    Write-Host "`n--- $($q.Key) (actual workspace) ---"
    try {
      $r=Invoke-RestMethod -Uri "https://api.loganalytics.azure.com/v1/workspaces/$workspace/query" -Headers $headers -Method Post -ContentType 'application/json' -Body (@{query=$q.Value;timespan='PT2H'}|ConvertTo-Json -Compress) -TimeoutSec 45
      $result=@(foreach($table in $r.tables){foreach($row in $table.rows){$record=[ordered]@{};for($i=0;$i -lt $table.columns.Count;$i++){$record[$table.columns[$i].name]=$row[$i]};[PSCustomObject]$record}})
      if($result.Count -gt 0){$result|Format-Table -AutoSize -Wrap}else{Write-Host 'No matching records yet. Not a passing ingestion test.'}
    } catch {Write-Warning "Query unavailable or data table not created: $($_.Exception.Message)"}
  }
} finally {Remove-Variable token,headers -ErrorAction SilentlyContinue}
