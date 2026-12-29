# Read-only: investigate the exact disposable NSG rule and Azure event timing.
# Do not broaden the detection evaluation or create artificial matches.
$ErrorActionPreference='Stop'
$root=Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
$dir=Join-Path $root 'results/raw'
$scenario=@(Import-Csv (Join-Path $dir 'scenario-positive.csv')|Where-Object {$_.Scenario -eq 'azure-management' -and $_.Execution -eq 'OK'})
if($scenario.Count -ne 1){throw 'Expected exactly one successful management scenario.'}
$begin=[datetime]::Parse($scenario[0].StartUTC).ToUniversalTime()
$finish=[datetime]::Parse($scenario[0].EndUTC).ToUniversalTime()
$from=$begin.AddMinutes(-2).ToString('yyyy-MM-ddTHH:mm:ss.fffffffZ')
$until=$finish.AddMinutes(10).ToString('yyyy-MM-ddTHH:mm:ss.fffffffZ')
$alertUntil=$finish.AddMinutes(30).ToString('yyyy-MM-ddTHH:mm:ss.fffffffZ')
$workspace=& az monitor log-analytics workspace list -g rg-soc-cloud-g3 --query '[0].customerId' -o tsv
if($LASTEXITCODE -ne 0 -or $workspace -notmatch '^[a-f0-9-]{36}$'){throw 'Workspace unavailable.'}
$token=& az account get-access-token --resource 'https://api.loganalytics.io' --query accessToken -o tsv
if($LASTEXITCODE -ne 0 -or -not $token){throw 'Query token unavailable.'}
$headers=@{Authorization="Bearer $token"}
$queries=[ordered]@{
  Activity=@"
AzureActivity
| where TimeGenerated between (datetime($from) .. datetime($until))
| where ResourceGroup =~ 'rg-soc-cloud-g3' or _ResourceId contains '/resourceGroups/rg-soc-cloud-g3/'
| where OperationNameValue contains 'NETWORKSECURITYGROUPS' and (OperationNameValue endswith '/WRITE' or OperationNameValue endswith '/DELETE')
| extend Target=coalesce(tostring(column_ifexists('ResourceId','')),tostring(_ResourceId))
| extend TestRule=extract(@'(?i)(soc-detection-test-[a-f0-9]{8})',1,strcat(Target,' ',tostring(column_ifexists('Properties',''))))
| extend SubmissionTime=todatetime(column_ifexists('EventSubmissionTimestamp',datetime(null)))
| project TimeGenerated, SubmissionTime, TestRule, OperationNameValue, ActivityStatusValue, CorrelationId
| order by TimeGenerated asc
"@
  Alert=@"
SecurityAlert | where TimeGenerated between (datetime($from) .. datetime($alertUntil))
| where AlertName startswith 'SOC-G3 R13 -'
| summarize arg_max(TimeGenerated,*) by SystemAlertId
| project TimeGenerated, StartTime, EndTime, AlertName, SystemAlertId
"@
}
try{
  Write-Host ('Original scenario: '+$begin.ToString('o')+' to '+$finish.ToString('o'))
  foreach($item in $queries.GetEnumerator()){
    $body=@{query=[string]$item.Value;timespan='PT12H'}|ConvertTo-Json -Compress
    $r=Invoke-RestMethod -Uri "https://api.loganalytics.azure.com/v1/workspaces/$workspace/query" -Headers $headers -Method Post -ContentType 'application/json' -Body $body -TimeoutSec 45
    $records=@(foreach($table in $r.tables){foreach($row in $table.rows){$obj=[ordered]@{};for($i=0;$i -lt $table.columns.Count;$i++){$obj[$table.columns[$i].name]=$row[$i]};[pscustomobject]$obj}})
    Write-Host "`n--- R13 $($item.Key): $($records.Count) records ---"
    if($records.Count){$records|Export-Csv -LiteralPath (Join-Path $dir ('r13-'+$item.Key.ToLowerInvariant()+'.csv')) -NoTypeInformation -Encoding UTF8; $records|Format-List}
  }
  Write-Host 'Inspect operation correlation, temporary rule name and actual alert window before concluding.'
}finally{Remove-Variable token,headers -ErrorAction SilentlyContinue}
