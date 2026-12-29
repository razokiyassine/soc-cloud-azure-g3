# Evaluate actual scenario windows and correlate to actual Sentinel incidents.
$ErrorActionPreference='Stop'
$root=Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
$dir=Join-Path $root 'results/raw'
$baseline=@(Import-Csv (Join-Path $dir 'scenario-baseline.csv'))
$positive=@(Import-Csv (Join-Path $dir 'scenario-positive.csv'))
$catalog=([IO.File]::ReadAllText((Join-Path $root 'detections/catalog.json'))|ConvertFrom-Json).rules
$workspace=& az monitor log-analytics workspace list -g rg-soc-cloud-g3 --query '[0].customerId' -o tsv
if($LASTEXITCODE -ne 0 -or $workspace -notmatch '^[a-f0-9-]{36}$'){throw 'Workspace unavailable.'}
$token=& az account get-access-token --resource 'https://api.loganalytics.io' --query accessToken -o tsv
if($LASTEXITCODE -ne 0 -or -not $token){throw 'Token unavailable.'}
$headers=@{Authorization="Bearer $token"}
function Get-UTC([string]$date){[DateTime]::Parse($date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ss.fffffffZ')}
function Invoke-Query([string]$q){
    $payload=@{query=$q;timespan='PT12H'}|ConvertTo-Json -Compress
    $r=Invoke-RestMethod -Uri "https://api.loganalytics.azure.com/v1/workspaces/$workspace/query" -Headers $headers -Method Post -ContentType 'application/json' -Body $payload -TimeoutSec 45
    foreach($table in $r.tables){foreach($row in $table.rows){$obj=[ordered]@{};for($i=0;$i -lt $table.columns.Count;$i++){$obj[$table.columns[$i].name]=$row[$i]};[pscustomobject]$obj}}
}
function Get-Scenario($rows,[string]$name){$match=@($rows|Where-Object {$_.Scenario -eq $name -and $_.Execution -eq 'OK'});if($match.Count -ne 1){return $null};return $match[0]}
function Window-Query([string]$text,$entry){
    $start=Get-UTC $entry.StartUTC;$end=Get-UTC $entry.EndUTC
    if(-not $text.Contains('TimeGenerated > ago(15m)')){throw 'Unexpected rule time filter.'}
    return $text.Replace('TimeGenerated > ago(15m)',"TimeGenerated between (datetime($start) .. datetime($end))")
}
try{
    $results=@(foreach($rule in $catalog){
        $id=[string]$rule.id;$num=[int]$id.Substring(1)
        if($num -le 4){$pName='app-auth-and-http';$bName='normal-test';$src=if($num -eq 4){'Syslog | where SyslogMessage contains "postgres"'}else{'Syslog | where SyslogMessage contains "soc-web"'}}
        elseif($num -eq 5){$pName='ssh-invalid-test';$bName='normal-test';$src='Syslog | where ProcessName contains "sshd"'}
        elseif($num -eq 6){$pName='local-account';$bName='normal-test';$src='Syslog | where Computer in~ ("soc-app","soc-test")'}
        elseif($num -le 11){$pName='kubernetes-audit';$bName='normal-kubernetes';$src='Syslog | where SyslogMessage contains "k3s-audit"'}
        elseif($num -le 13){$pName='azure-management';$bName='normal-test';$src='AzureActivity | where ResourceGroup =~ "rg-soc-cloud-g3" or _ResourceId contains "/resourceGroups/rg-soc-cloud-g3/"'}
        else{$pName='blob-operations';$bName='normal-blob';$src='StorageBlobLogs | where _ResourceId contains "/resourceGroups/rg-soc-cloud-g3/"'}
        $p=Get-Scenario $positive $pName;$b=Get-Scenario $baseline $bName
        $pos=$null;$neg=$null;$source=$null;$incident=$null;$delay=$null;$status='INCOMPLETE';$note='Scenario execution missing or failed.'
        if($p -and $b){
            try{
                $q=[IO.File]::ReadAllText((Join-Path $root ('detections/'+$rule.query_file)))
                $posRows=@(Invoke-Query ((Window-Query $q $p)+' | summarize Hits=count(), FirstHit=min(TimeGenerated)'))
                $negRows=@(Invoke-Query ((Window-Query $q $b)+' | summarize Hits=count()'))
                $sourceRows=@(Invoke-Query ($src+' | where TimeGenerated between (datetime('+(Get-UTC $b.StartUTC)+') .. datetime('+(Get-UTC $b.EndUTC)+')) | summarize Events=count()'))
                $pos=[int]$posRows[0].Hits;$neg=[int]$negRows[0].Hits;$source=[int]$sourceRows[0].Events
                $begin=Get-UTC $p.StartUTC;$end=[DateTime]::Parse($p.EndUTC).ToUniversalTime().AddMinutes(30).ToString('yyyy-MM-ddTHH:mm:ss.fffffffZ')
                $iq=@"
let A=SecurityAlert | where AlertName startswith "SOC-G3 $id -" | where TimeGenerated between (datetime($begin) .. datetime($end)) | project SystemAlertId, AlertTime=TimeGenerated;
SecurityIncident | where Title startswith "SOC-G3 $id -" | summarize arg_max(TimeGenerated, *) by IncidentNumber | mv-expand AlertId=AlertIds to typeof(string) | join kind=inner A on `$left.AlertId == `$right.SystemAlertId | summarize Incidents=dcount(IncidentNumber), FirstAlert=min(AlertTime)
"@
                try{$ir=@(Invoke-Query $iq);$incident=[int]$ir[0].Incidents;if($incident -gt 0 -and $pos -gt 0 -and $posRows[0].FirstHit -and $ir[0].FirstAlert){$delay=[Math]::Round(([DateTime]::Parse($ir[0].FirstAlert)-[DateTime]::Parse($posRows[0].FirstHit)).TotalSeconds,1)}}catch{$incident=$null}
                if($pos -gt 0 -and $neg -eq 0 -and $source -gt 0 -and $incident -gt 0){$status='PASS';$note='Positive match, observed normal source without match, linked incident.'}
                elseif($neg -gt 0){$status='REVIEW';$note='Negative window matched; investigate overlap or false positive.'}
                else{$note='Await/inspect source ingestion, positive match or linked incident.'}
            }catch{$note='Query failed: '+$_.Exception.Message}
        }
        [pscustomobject]@{Rule=$id;PositiveHits=$pos;BaselineHits=$neg;BaselineSourceEvents=$source;LinkedIncidents=$incident;AlertLatencySeconds=$delay;Result=$status;Detail=$note}
    })
    $results|Export-Csv -LiteralPath (Join-Path $dir 'detection-evaluation.csv') -Encoding UTF8 -NoTypeInformation
    $results|Select-Object Rule,PositiveHits,BaselineHits,BaselineSourceEvents,LinkedIncidents,AlertLatencySeconds,Result|Format-Table -AutoSize
    Write-Host "Strictly validated rules: $(@($results|Where-Object Result -eq 'PASS').Count)/15. INCOMPLETE is not a false negative or a true negative."
}finally{Remove-Variable token,headers -ErrorAction SilentlyContinue}
