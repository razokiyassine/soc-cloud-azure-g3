# Read-only proof of actual provider management and Blob data-plane events.
$ErrorActionPreference='Stop'
$workspace=& az monitor log-analytics workspace list -g rg-soc-cloud-g3 --query '[0].customerId' -o tsv
if($LASTEXITCODE -ne 0 -or $workspace -notmatch '^[a-f0-9-]{36}$'){throw 'Lab workspace ID unavailable.'}
$token=& az account get-access-token --resource 'https://api.loganalytics.io' --query accessToken -o tsv
if($LASTEXITCODE -ne 0 -or -not $token){throw 'Query token unavailable.'}
$headers=@{Authorization="Bearer $token"}
$queries=[ordered]@{
  'Azure management and IAM'='AzureActivity | where TimeGenerated > ago(2h) | where ResourceGroup =~ "rg-soc-cloud-g3" or _ResourceId contains "/resourceGroups/rg-soc-cloud-g3/" | summarize Events=count(), Last=max(TimeGenerated) by OperationNameValue, ActivityStatusValue | order by Last desc | take 15'
  'Blob data-plane'='StorageBlobLogs | where TimeGenerated > ago(2h) | where _ResourceId contains "/resourceGroups/rg-soc-cloud-g3/" | summarize Events=count(), Last=max(TimeGenerated) by OperationName, StatusCode, AuthenticationType | order by Last desc | take 20'
}
try {
  foreach($entry in $queries.GetEnumerator()){
    Write-Host "`n--- $($entry.Key) ---"
    try {
      $r=Invoke-RestMethod -Uri "https://api.loganalytics.azure.com/v1/workspaces/$workspace/query" -Headers $headers -Method Post -ContentType 'application/json' -Body (@{query=[string]$entry.Value;timespan='PT2H'}|ConvertTo-Json -Compress) -TimeoutSec 45
      $result=@(foreach($table in $r.tables){foreach($row in $table.rows){$obj=[ordered]@{};for($i=0;$i -lt $table.columns.Count;$i++){$obj[$table.columns[$i].name]=$row[$i]};[pscustomobject]$obj}})
      if($result.Count){$result|Format-Table -AutoSize -Wrap}else{Write-Host 'No matching records. Not yet a passing ingestion test.'}
    }catch{Write-Warning "Query not available: $($_.Exception.Message)"}
  }
}finally{Remove-Variable token,headers -ErrorAction SilentlyContinue}
