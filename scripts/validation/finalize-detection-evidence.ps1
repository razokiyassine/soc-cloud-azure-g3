# Offline, strict reconciliation of actual R13 evidence. Original evaluation is retained.
$ErrorActionPreference='Stop'
$root=Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
$dir=Join-Path $root 'results/raw'
$evaluation=@(Import-Csv (Join-Path $dir 'detection-evaluation.csv'))
$scenarios=@(Import-Csv (Join-Path $dir 'scenario-positive.csv'))
$activity=@(Import-Csv (Join-Path $dir 'r13-activity.csv'))
$alerts=@(Import-Csv (Join-Path $dir 'r13-alert.csv'))
$incidents=@(Import-Csv (Join-Path $dir 'incidents-actual.csv'))
function UTC([string]$s){[DateTimeOffset]::Parse($s).UtcDateTime}
if($evaluation.Count -ne 15 -or @($evaluation.Rule|Sort-Object -Unique).Count -ne 15){throw 'Expected 15 distinct evaluated rules.'}
$row=@($evaluation|Where-Object Rule -eq 'R13')
$test=@($scenarios|Where-Object {$_.Scenario -eq 'azure-management' -and $_.Execution -eq 'OK'})
if($row.Count -ne 1 -or $test.Count -ne 1 -or [int]$row[0].BaselineHits -ne 0 -or [int]$row[0].BaselineSourceEvents -lt 1){throw 'R13 baseline or executed test evidence incomplete.'}
$write=@($activity|Where-Object {$_.TestRule -match '^soc-detection-test-[0-9a-f]{8}$' -and $_.OperationNameValue -like '*/SECURITYRULES/WRITE' -and $_.ActivityStatusValue -eq 'Success'})
if($write.Count -ne 1){throw 'Need exactly one successful WRITE on a disposable test rule.'}
$w=$write[0];$writes=@($activity|Where-Object {$_.CorrelationId -eq $w.CorrelationId -and $_.TestRule -eq $w.TestRule -and $_.OperationNameValue -like '*/SECURITYRULES/WRITE'})
$start=@($writes|Where-Object ActivityStatusValue -eq 'Start')
$accept=@($writes|Where-Object ActivityStatusValue -eq 'Accept')
$delete=@($activity|Where-Object {$_.TestRule -eq $w.TestRule -and $_.OperationNameValue -like '*/SECURITYRULES/DELETE' -and $_.ActivityStatusValue -eq 'Success'})
if($start.Count -ne 1 -or $accept.Count -ne 1 -or $delete.Count -ne 1){throw 'Need correlated Start/Accept/Success and cleanup on the same rule.'}
$scenarioStart=UTC $test[0].StartUTC;$scenarioEnd=UTC $test[0].EndUTC
$eventTime=UTC $w.TimeGenerated;$operationStart=UTC $start[0].TimeGenerated;$operationAccept=UTC $accept[0].TimeGenerated;$cleanup=UTC $delete[0].TimeGenerated
if($operationStart -lt $scenarioStart -or $operationStart -gt $scenarioEnd.AddSeconds(15) -or $eventTime -gt $scenarioEnd.AddSeconds(15) -or $cleanup -gt $scenarioEnd.AddSeconds(15) -or $operationAccept -lt $operationStart -or $eventTime -lt $operationAccept -or $cleanup -lt $eventTime){throw 'Operation chronology not within bounded correlation tolerance.'}
$a=@($alerts|Where-Object {$_.AlertName -like 'SOC-G3 R13 -*' -and (UTC $_.StartTime) -eq $eventTime -and (UTC $_.EndTime) -eq $eventTime})
if($a.Count -ne 1){throw 'R13 alert source time must exactly equal the unique successful WRITE timestamp.'}
# PS 5.1 emits a JSON array as one pipeline object; PS 7 enumerates it.
# Assign the parsed value first, then enumerate explicitly (works in both).
$alertId=[string]$a[0].SystemAlertId
$linked=@(foreach($candidate in $incidents){
    if($candidate.Rule -ne 'R13'){continue}
    $parsedIds=ConvertFrom-Json -InputObject ([string]$candidate.AlertIds)
    $matches=@(foreach($idValue in $parsedIds){if([string]$idValue -ceq $alertId){[string]$idValue}})
    if($matches.Count -eq 1){$candidate}
})
if($linked.Count -ne 1){throw 'Alert ID not uniquely linked to a real R13 incident.'}
$delay=[Math]::Round(((UTC $a[0].TimeGenerated)-$eventTime).TotalSeconds,1)
if($delay -lt 0){throw 'Invalid alert latency.'}
$row[0].PositiveHits='1';$row[0].LinkedIncidents='1';$row[0].AlertLatencySeconds=[string]$delay;$row[0].Result='PASS'
$row[0].Detail='Correlated exact WRITE timestamp to actual alert StartTime/EndTime and incident AlertIds; disposable rule WRITE/DELETE verified. Original strict window returned 0; provider event timestamps followed script end by seconds.'
$final=Join-Path $dir 'detection-evaluation-final.csv'
$evaluation|Export-Csv -LiteralPath $final -Encoding UTF8 -NoTypeInformation
$pass=@($evaluation|Where-Object Result -eq 'PASS');$known=@($evaluation|Where-Object {[int]$_.BaselineSourceEvents -gt 0});$negativeMatches=@($known|Where-Object {[int]$_.BaselineHits -gt 0})
$latencies=@($pass|ForEach-Object {[double]$_.AlertLatencySeconds});$m=$latencies|Measure-Object -Average -Minimum -Maximum
Write-Host ('R13 successful operation offset after scenario end: {0:N3} seconds' -f ($eventTime-$scenarioEnd).TotalSeconds)
Write-Host ('R13 exact alert source time and incident #{0}: PASS; latency {1:N1} seconds; cleanup confirmed' -f $linked[0].IncidentNumber,$delay)
$evaluation|Select-Object Rule,PositiveHits,BaselineHits,BaselineSourceEvents,LinkedIncidents,AlertLatencySeconds,Result|Format-Table -AutoSize
Write-Host "Final validated rules: $($pass.Count)/15; baseline windows matched: $($negativeMatches.Count)/$($known.Count)"
Write-Host ('Detection latency mean {0:N2}s; min {1:N1}s; max {2:N1}s' -f $m.Average,$m.Minimum,$m.Maximum)
Write-Host 'Original evaluation preserved; final correlated evaluation stored separately. Baseline rate is lab-only, not a production FPR estimate.'
