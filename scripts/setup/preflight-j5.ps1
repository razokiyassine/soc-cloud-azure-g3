# J5/J6 read-only source preflight; no provider registration or deployment.
$ErrorActionPreference='Stop'
$root=(Resolve-Path (Join-Path $PSScriptRoot '../..')).Path
$state=[IO.File]::ReadAllText((Join-Path $root 'infrastructure/terraform/terraform.tfstate'))|ConvertFrom-Json
$groups=@($state.resources|Where-Object {$_.type -eq 'azurerm_resource_group' -and $_.name -eq 'lab'}|ForEach-Object {$_.instances}|Where-Object {$_.attributes.name -eq 'rg-soc-cloud-g3'})
if($groups.Count -ne 1){throw 'Lab group not found.'}
$sub=($groups[0].attributes.id -split '/')[2]
$active=& az account show --query id -o tsv --only-show-errors
if($LASTEXITCODE -ne 0 -or $active -ne $sub){throw 'Wrong subscription.'}
$workspace=& az monitor log-analytics workspace show -g rg-soc-cloud-g3 -n law-soc-cloud-g3-00000000 --query customerId -o tsv --only-show-errors
if($LASTEXITCODE -ne 0 -or $workspace -notmatch '^[a-f0-9-]{36}$'){throw 'Workspace unavailable.'}
$token=& az account get-access-token --resource 'https://api.loganalytics.io' --query accessToken -o tsv --only-show-errors
if($LASTEXITCODE -ne 0 -or -not $token){throw 'Query token unavailable.'}
$headers=@{Authorization="Bearer $token"}
$queries=[ordered]@{
    Heartbeat=@"
Heartbeat
| where TimeGenerated > ago(24h) and Computer in~ ('soc-app','soc-test')
| summarize Events=count(), Last=max(TimeGenerated) by Computer
"@
    Syslog=@"
Syslog
| where TimeGenerated > ago(24h) and Computer in~ ('soc-app','soc-test')
| summarize Events=count(), Last=max(TimeGenerated) by Computer, Facility
"@
    AzureActivity=@"
AzureActivity
| where TimeGenerated > ago(48h)
| where ResourceGroup =~ 'rg-soc-cloud-g3' or _ResourceId contains '/resourceGroups/rg-soc-cloud-g3/'
| where ActivityStatusValue in~ ('Success','Succeeded')
| summarize Events=count(), Last=max(TimeGenerated) by OperationNameValue
| top 25 by Events desc
"@
    StorageBlobLogs=@"
StorageBlobLogs
| where TimeGenerated > ago(24h) and _ResourceId contains '/resourceGroups/rg-soc-cloud-g3/'
| summarize Events=count(), Last=max(TimeGenerated) by OperationName, StatusCode
| top 15 by Events desc
"@
    NTANetAnalytics=@"
NTANetAnalytics
| where TimeGenerated > ago(24h)
| where tostring(column_ifexists('FlowLogResourceId','')) endswith '/fl-vnet-soc-cloud-g3-v2'
| summarize Events=count(), Last=max(TimeGenerated)
"@
}
try{
    foreach($entry in $queries.GetEnumerator()){
        Write-Host "`n--- $($entry.Key) ---"
        try{
            $r=Invoke-RestMethod -Uri "https://api.loganalytics.azure.com/v1/workspaces/$workspace/query" -Headers $headers -Method Post -ContentType 'application/json' -Body (@{query=[string]$entry.Value;timespan='PT48H'}|ConvertTo-Json -Compress) -TimeoutSec 40
            $rows=@(foreach($table in $r.tables){foreach($row in $table.rows){$obj=[ordered]@{};for($i=0;$i -lt $table.columns.Count;$i++){$obj[$table.columns[$i].name]=$row[$i]};[pscustomobject]$obj}})
            if($rows.Count){$rows|Format-Table -AutoSize}else{Write-Host 'No matching records.'}
        }catch{Write-Warning 'Query failed or table unavailable; not a validated source.'}
    }
}finally{Remove-Variable token,headers -ErrorAction SilentlyContinue}
Write-Host 'Read-only source inventory. No Sentinel rules, DCR or resources changed.'