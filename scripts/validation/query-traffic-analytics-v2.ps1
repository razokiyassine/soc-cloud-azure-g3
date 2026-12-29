# Read actual aggregated Traffic Analytics records, no changes.
$ErrorActionPreference='Stop'
$root=(Resolve-Path (Join-Path $PSScriptRoot '../..')).Path
$state=[IO.File]::ReadAllText((Join-Path $root 'infrastructure/terraform/terraform.tfstate'))|ConvertFrom-Json
$rg=@($state.resources|Where-Object {$_.type -eq 'azurerm_resource_group' -and $_.name -eq 'lab'}|ForEach-Object {$_.instances})
if($rg.Count -ne 1 -or $rg[0].attributes.name -ne 'rg-soc-cloud-g3'){throw 'Cannot identify lab.'}
$sub=([string]$rg[0].attributes.id -split '/')[2]
$active=& az account show --query id -o tsv --only-show-errors
if($LASTEXITCODE -ne 0 -or $active -ne $sub){throw 'Wrong subscription.'}
$workspace=& az monitor log-analytics workspace show -g rg-soc-cloud-g3 -n law-soc-cloud-g3-00000000 --query customerId -o tsv --only-show-errors
if($LASTEXITCODE -ne 0 -or $workspace -notmatch '^[a-f0-9-]{36}$'){throw 'Workspace unavailable.'}
$token=& az account get-access-token --resource 'https://api.loganalytics.io' --query accessToken -o tsv
if($LASTEXITCODE -ne 0 -or -not $token){throw 'Query token unavailable.'}
$headers=@{Authorization="Bearer $token"}
$q=@'
NTANetAnalytics
| where TimeGenerated > ago(24h)
| where SubType == "FlowLog"
| where FlowLogResourceId endswith "/fl-vnet-soc-cloud-g3-v2"
| where SrcIp == "10.42.20.4" and DestIp == "10.42.10.4" and L4Protocol == "T"
| where DestPort in (22, 30080, 6443, 5432)
| summarize Rows=count(), FirstFlow=min(FlowStartTime), LastFlow=max(FlowEndTime), LastProcessed=max(TimeProcessed) by SrcIp, DestIp, DestPort, FlowStatus
| order by DestPort asc, FlowStatus asc
'@
try{
    $r=Invoke-RestMethod -Uri "https://api.loganalytics.azure.com/v1/workspaces/$workspace/query" -Headers $headers -Method Post -ContentType 'application/json' -Body (@{query=$q;timespan='PT24H'}|ConvertTo-Json -Compress) -TimeoutSec 45
    $rows=@(foreach($tbl in $r.tables){foreach($row in $tbl.rows){$obj=[ordered]@{};for($i=0;$i -lt $tbl.columns.Count;$i++){$obj[$tbl.columns[$i].name]=$row[$i]};[pscustomobject]$obj}})
    if(-not $rows.Count){Write-Host 'No matching Traffic Analytics rows yet; ingestion not validated.';return}
    $rows|Format-Table -AutoSize
    $checks=@(foreach($pair in @(@{Port=22;Status='A'},@{Port=30080;Status='A'},@{Port=6443;Status='D'},@{Port=5432;Status='D'})){
        $hits=@($rows|Where-Object {$_.DestPort -eq $pair.Port -and $_.FlowStatus -eq $pair.Status})
        [pscustomobject]@{Port=$pair.Port;Expected=$pair.Status;Observed=($hits.Count -gt 0)}
    })
    $checks|Format-Table -AutoSize
    Write-Host "Expected flow classes observed: $(@($checks|Where-Object {$_.Observed}).Count)/4. Rows are aggregated records, not packet or connection counts."
}catch{Write-Warning 'Query/table unavailable. Wait for processing; if persistent, inspect workspace/table and TA status.'}
finally{Remove-Variable token,headers -ErrorAction SilentlyContinue}
