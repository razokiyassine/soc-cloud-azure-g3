param([Parameter(Mandatory=$true)][ValidateSet('notify','ticket','containment')][string]$Playbook,[Parameter(Mandatory=$true)][int]$IncidentNumber)
# Analyst-triggered workflow for a real lab incident. The SAS URL is never printed.
$ErrorActionPreference='Stop'
$root=Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
$rg='rg-soc-cloud-g3';$nsg='nsg-app-soc-cloud-g3';$workflowName="la-soc-cloud-g3-$Playbook"
$workspace=& az monitor log-analytics workspace list -g $rg --query '[0].id' -o tsv
if($LASTEXITCODE -ne 0 -or $workspace -notlike '*/workspaces/law-soc-cloud-g3-*'){throw 'Lab workspace unavailable.'}
$workflow=& az resource show -g $rg -n $workflowName --resource-type Microsoft.Logic/workflows --query id -o tsv
if($LASTEXITCODE -ne 0 -or $workflow -notlike "*/workflows/$workflowName"){throw 'Lab Logic App unavailable.'}
$token=& az account get-access-token --resource 'https://management.azure.com/' --query accessToken -o tsv
if($LASTEXITCODE -ne 0 -or -not $token){throw 'Management token unavailable.'}
$headers=@{Authorization="Bearer $token"}
$arm='https://management.azure.com';$incidentBase="$arm$workspace/providers/Microsoft.SecurityInsights/incidents"
$version='2025-09-01';$logicVersion='2016-06-01';$logic="$arm$workflow"
function Read-Arm([string]$url){Invoke-RestMethod -Uri $url -Method Get -Headers $headers -TimeoutSec 45}
function Rules { $r=& az network nsg rule list -g $rg --nsg-name $nsg -o json|ConvertFrom-Json;if($LASTEXITCODE -ne 0){throw 'Cannot inspect APP NSG.'};$r }
function Probe([string]$mode){
    Push-Location $root
    try{$out=& az vm run-command invoke -g $rg -n vm-test-soc-cloud-g3 --command-id RunShellScript --scripts '@scripts/linux/probe-containment.sh' --parameters $mode --query 'value[].message' -o tsv;$code=$LASTEXITCODE}finally{Pop-Location}
    $s=$out -join "`n";Write-Host $s
    if($code -ne 0 -or $s -notmatch 'PASS'){throw "Network verification $mode failed."}
}
function Wait-Run([datetime]$from,[int]$timeoutSeconds){
    $until=[DateTime]::UtcNow.AddSeconds($timeoutSeconds)
    do{
        $runs=(Read-Arm "${logic}/runs?api-version=$logicVersion").value
        $matches=@($runs|Where-Object {[DateTime]::Parse($_.properties.startTime).ToUniversalTime() -ge $from.AddSeconds(-2)})
        if($matches.Count -gt 1){throw 'Multiple new runs found; inspect run history. Do not claim a unique match.'}
        if($matches.Count -eq 1){$run=$matches[0];$status=$run.properties.status;if($status -in @('Succeeded','Failed','Cancelled','TimedOut','Aborted')){Write-Host "Workflow run: $status";if($status -ne 'Succeeded'){throw "Workflow failed ($status). Open its run history."};return $run.name}}
        Start-Sleep -Seconds 8
    }while([DateTime]::UtcNow -lt $until)
    throw 'Workflow completion not yet confirmed. Inspect the Azure run history.'
}
$callback=$null;$approved=$false;$ruleName=$null
try{
    $list=(Read-Arm "${incidentBase}?api-version=$version").value
    $matching=@($list|Where-Object {$_.properties.incidentNumber -eq $IncidentNumber -and $_.properties.title -like 'SOC-G3 R*'})
    if($matching.Count -ne 1 -or $matching[0].name -notmatch '^[a-fA-F0-9-]{36}$'){throw 'Select exactly one real SOC-G3 incident number.'}
    $incident=$matching[0];$incUri="$incidentBase/$($incident.name)"
    Write-Host "Real incident #$IncidentNumber : $($incident.properties.title)"
    if($Playbook -eq 'containment'){
        $rules=@(Rules)
        if(@($rules|Where-Object {$_.priority -eq 105 -or $_.name -like 'soc-soar-*'}).Count){throw 'Existing containment or priority 105 collision; stop.'}
        Probe 'allowed'
        Write-Host 'Only TEST -> APP TCP/30080 will be denied temporarily. SSH is unchanged. Workflow removes its own rule after 2 minutes.'
        if((Read-Host 'Type CONFINER to approve this temporary private lab action') -cne 'CONFINER'){throw 'No approval; workflow not invoked.'}
        $approved=$true
    }
    $kind=if($Playbook -eq 'ticket'){'tasks'}else{'comments'}
    $old=@((Read-Arm "${incUri}/${kind}?api-version=$version").value|ForEach-Object name)
    $callback=(Invoke-RestMethod -Uri "${logic}/triggers/manual/listCallbackUrl?api-version=$logicVersion" -Method Post -Headers $headers -TimeoutSec 45).value
    if(-not $callback -or $callback -notlike 'https://*'){throw 'No HTTPS callback available.'}
    $payload=@{incident_id=[string]$incident.name;human_approval=$approved}|ConvertTo-Json -Compress
    $start=[DateTime]::UtcNow
    try{$resp=Invoke-WebRequest -Uri $callback -UseBasicParsing -Method Post -ContentType 'application/json' -Body $payload -TimeoutSec 30;Write-Host "Trigger accepted: HTTP $($resp.StatusCode)"}catch{throw 'Trigger invocation not confirmed. Check Logic App run history; callback suppressed.'}
    $callback=$null
    if($Playbook -eq 'containment'){
        $deadline=[DateTime]::UtcNow.AddSeconds(75)
        do{$active=@(Rules|Where-Object {$_.name -like 'soc-soar-*' -and $_.priority -eq 105 -and $_.access -eq 'Deny'});if($active.Count -eq 1){$ruleName=$active[0].name;break};if($active.Count -gt 1){throw 'Unexpected multiple containment rules.'};Start-Sleep -Seconds 4}while([DateTime]::UtcNow -lt $deadline)
        if(-not $ruleName){throw 'Temporary denial not observed.'}
        Write-Host "Restricted temporary NSG rule present: $ruleName"
        Probe 'blocked'
    }
    $run=Wait-Run $start 300
    if($Playbook -eq 'containment'){
        if(@(Rules|Where-Object name -eq $ruleName).Count){throw 'Temporary rule remains; inspect and restore immediately.'}
        Write-Host 'Temporary NSG rule removed.'
        Probe 'allowed'
    }
    $new=@((Read-Arm "${incUri}/${kind}?api-version=$version").value|Where-Object name -notin $old)
    $expected=if($Playbook -eq 'notify'){'PB01 - notification SOC'}elseif($Playbook -eq 'ticket'){'PB02 - Investigation SOC'}else{'PB03 - Confinement temporaire'}
    $record=@($new|Where-Object {($_.properties.title -like "$expected*") -or ($_.properties.message -like "$expected*")})
    if($record.Count -ne 1){throw 'Expected new task/comment not uniquely proven. Inspect actual incident.'}
    Write-Host "New Sentinel $kind record verified: PASS"
    $file=Join-Path $root "results/raw/soar-$Playbook.csv"
    [pscustomobject]@{Playbook=$Playbook;IncidentNumber=$IncidentNumber;RunName=$run;StartUTC=$start.ToString('o');EndUTC=[DateTime]::UtcNow.ToString('o');CloudRun='Succeeded';SentinelRecord='Verified';Network=if($Playbook -eq 'containment'){'Allowed-Blocked-Restored'}else{'NotApplicable'};ExternalMail=if($Playbook -eq 'notify'){'NotVerified'}else{'NotApplicable'}}|Export-Csv -LiteralPath $file -NoTypeInformation -Encoding UTF8
    Write-Host 'Validated workflow run and real Sentinel record. External mail, if selected, requires separate delivery evidence.'
}finally{
    if($Playbook -eq 'containment' -and $approved -and $ruleName){try{if(@(Rules|Where-Object name -eq $ruleName).Count){Write-Warning "Temporary rule still present. Wait for automatic restoration; if the workflow fails, remove only $ruleName using the documented emergency cleanup."}}catch{Write-Warning 'Cannot verify cleanup; inspect the APP NSG immediately.'}}
    Remove-Variable callback,token,headers -ErrorAction SilentlyContinue
}
