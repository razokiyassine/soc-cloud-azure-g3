# Read-only audit evidence; never return secret values, tokens, caller IDs or request URIs.
$ErrorActionPreference='Stop'
$workspaceRaw=(& az monitor log-analytics workspace show -g rg-soc-cloud-g3 -n law-soc-cloud-g3-00000000 --query '{customerId:customerId,id:id}' -o json --only-show-errors)
if($LASTEXITCODE -ne 0){throw 'Lab workspace unavailable.'}
$workspaceInfo=($workspaceRaw -join "`n")|ConvertFrom-Json
$workspace=$workspaceInfo.customerId
if($workspace -notmatch '^[a-f0-9-]{36}$' -or -not $workspaceInfo.id){throw 'Lab workspace unavailable.'}
$vaultId=([string]$workspaceInfo.id -replace '/providers/Microsoft.OperationalInsights/workspaces/[^/]+$','/providers/Microsoft.KeyVault/vaults/kv-socg3-v2-00000000')
if($vaultId -eq $workspaceInfo.id){throw 'Cannot identify lab vault.'}
$diagRaw=& az monitor diagnostic-settings show --resource $vaultId --name diag-kv-soc-cloud-g3-v2 -o json --only-show-errors
if($LASTEXITCODE -ne 0){throw 'Key Vault diagnostic setting unavailable.'}
$diag=($diagRaw -join "`n")|ConvertFrom-Json
if($diag.workspaceId -ne $workspaceInfo.id -or @($diag.logs|Where-Object {$_.category -eq 'AuditEvent' -and $_.enabled -eq $true}).Count -ne 1){throw 'Diagnostic destination or AuditEvent does not match expected configuration.'}
Write-Host 'Diagnostic AuditEvent enabled; destination matches lab workspace.'
$token=(& az account get-access-token --resource 'https://api.loganalytics.io' --query accessToken -o tsv)
if($LASTEXITCODE -ne 0 -or -not $token){throw 'Query token unavailable.'}
$headers=@{Authorization="Bearer $token"}
$query=@'
union isfuzzy=true withsource=SourceTable AzureDiagnostics, AZKVAuditLogs
| where TimeGenerated > ago(24h)
| where _ResourceId contains "/vaults/kv-socg3-v2-00000000" and _ResourceId contains "/resourceGroups/rg-soc-cloud-g3/"
| where SourceTable endswith "AZKVAuditLogs" or tostring(column_ifexists("Category","")) == "AuditEvent"
| where OperationName startswith "Secret"
| extend Result=tostring(column_ifexists("ResultType","")), Signature=tostring(column_ifexists("ResultSignature","")), Http=tostring(column_ifexists("HttpStatusCode",""))
| summarize Events=count(), Last=max(TimeGenerated) by SourceTable, OperationName, Result, Signature, Http
| order by Last desc
'@
try {
    $r=Invoke-RestMethod -Uri "https://api.loganalytics.azure.com/v1/workspaces/$workspace/query" -Headers $headers -Method Post -ContentType 'application/json' -Body (@{query=$query;timespan='PT24H'}|ConvertTo-Json -Compress) -TimeoutSec 45
    $rows=@(foreach($table in $r.tables){foreach($row in $table.rows){$obj=[ordered]@{};for($i=0;$i -lt $table.columns.Count;$i++){$obj[$table.columns[$i].name]=$row[$i]};[pscustomobject]$obj}})
    if($rows.Count){$rows|Format-Table -AutoSize;Write-Host 'Audit events observed. Review results; this is not Sentinel alert validation.'}
    else{
        Write-Host 'No matching secret audit events. Checking both tables independently (48h, aggregate only).'
        foreach($tableName in @('AzureDiagnostics','AZKVAuditLogs')){
            $q=@"
$tableName
| where TimeGenerated > ago(48h)
| extend Rid=coalesce(tostring(column_ifexists("_ResourceId","")),tostring(column_ifexists("ResourceId","")))
| where Rid contains "/vaults/kv-socg3-v2-00000000" and Rid contains "/resourceGroups/rg-soc-cloud-g3/"
| summarize Events=count(), Latest=max(TimeGenerated) by OperationName
| order by Latest desc
"@
            try{
                $check=Invoke-RestMethod -Uri "https://api.loganalytics.azure.com/v1/workspaces/$workspace/query" -Headers $headers -Method Post -ContentType 'application/json' -Body (@{query=$q;timespan='PT48H'}|ConvertTo-Json -Compress) -TimeoutSec 45
                Write-Host "$tableName : query succeeded."
                $events=@(foreach($tbl in $check.tables){foreach($rr in $tbl.rows){[pscustomobject]@{Operation=$rr[0];Events=$rr[1];Latest=$rr[2]}}})
                if($events.Count){$events|Format-Table -AutoSize}else{Write-Host 'No lab vault records.'}
            }catch{Write-Host "$tableName : table/query unavailable."}
        }
        Write-Host 'No secret audit ingestion validated by the original query. Review broader evidence; no diagnostic changes.'
    }
}catch{
    Write-Warning 'Key Vault audit query not available yet. Check table and ingestion after a delay.'
}finally{Remove-Variable token,headers -ErrorAction SilentlyContinue}
