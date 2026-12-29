param([ValidateSet('baseline','positive')][string]$Mode='baseline',[switch]$Resume)
# Only actual controlled scenarios. Requires all 15 Sentinel rules installed.
$ErrorActionPreference='Stop'
$root=Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
$dir=Join-Path $root 'results/raw';New-Item -ItemType Directory -Path $dir -Force|Out-Null
$file=Join-Path $dir "scenario-$Mode.csv"
$tf=Join-Path $root 'infrastructure/terraform'
Push-Location $tf
try{$rules=@(terraform state list|Where-Object {$_ -match '^azurerm_sentinel_alert_rule_scheduled\.lab\['});if($LASTEXITCODE -ne 0 -or $rules.Count -ne 15){throw 'Install and verify all 15 Sentinel rules first.'}}finally{Pop-Location}
if($Mode -eq 'positive' -and -not (Test-Path -LiteralPath (Join-Path $dir 'scenario-baseline.csv'))){throw 'Run baseline first.'}
$storage=az storage account list -g rg-soc-cloud-g3 --query '[0].name' -o tsv
if($LASTEXITCODE -ne 0 -or $storage -notmatch '^stsoccloudg3[a-z0-9]{8}$'){throw 'Lab storage account unavailable.'}
$records=New-Object 'System.Collections.Generic.List[object]'
if($Resume){
    if(-not (Test-Path -LiteralPath $file)){throw 'No prior scenario CSV to resume.'}
    foreach($row in (Import-Csv -LiteralPath $file)){if($row.Mode -ne $Mode){throw 'Unexpected scenario mode in CSV.'};$records.Add($row)}
    Write-Host "Resume: $(@($records|Where-Object Execution -eq 'OK').Count) successful scenario(s) kept."
}elseif(Test-Path -LiteralPath $file){
    throw 'Existing scenario evidence found. Use -Resume to keep successful tests; do not overwrite it.'
}
function Done([string]$name){return (@($records|Where-Object {$_.Scenario -eq $name -and $_.Execution -eq 'OK'}).Count -gt 0)}
function Save-Record([string]$name,[datetime]$start,[string]$expected,[bool]$passed){
    for($i=$records.Count-1;$i -ge 0;$i--){if($records[$i].Scenario -eq $name){$records.RemoveAt($i)}}
    $records.Add([pscustomobject]@{Mode=$Mode;Scenario=$name;StartUTC=$start.ToString('o');EndUTC=[DateTime]::UtcNow.ToString('o');ExpectedRules=$expected;Execution=if($passed){'OK'}else{'FAIL'}})
    $records|Export-Csv -LiteralPath $file -NoTypeInformation -Encoding UTF8
}
function Run-VM([string]$name,[string]$vm,[string]$script,[string[]]$parameters,[string]$marker,[string]$expected){
    if(Done $name){Write-Host "SKIP $name (previous successful evidence retained)";return}
    $start=[DateTime]::UtcNow;Write-Host "`n--- $name / $vm ---"
    $argsList=@('vm','run-command','invoke','-g','rg-soc-cloud-g3','-n',"vm-$vm-soc-cloud-g3",'--command-id','RunShellScript','--scripts',"@$script")
    if($parameters.Count){$argsList+=@('--parameters')+$parameters}
    $argsList+=@('--query','value[].message','-o','tsv')
    $output=(& az @argsList);$exit=$LASTEXITCODE;$joined=$output -join "`n";Write-Host $joined
    $passed=($exit -eq 0 -and $joined.Contains($marker))
    Save-Record $name $start $expected $passed
    if(-not $passed){throw "Scenario $name did not produce its completion marker; stop and inspect."}
}
Push-Location $root
try{
    if($Mode -eq 'baseline'){
        Run-VM 'normal-test' 'test' 'scripts/linux/scenario-baseline-test.sh' @() 'Baseline TEST UTC end:' 'R01-R06,R12,R13:no-match'
        Run-VM 'normal-kubernetes' 'app' 'scripts/linux/scenario-kubernetes.sh' @('baseline') 'ordinary authorized resource reads' 'R07-R11:no-match'
        Run-VM 'normal-blob' 'app' 'scripts/linux/verify-blob-identity.sh' @($storage,'baseline') 'permitted Blob list only' 'R14-R15:no-match'
    }else{
        Run-VM 'app-auth-and-http' 'app' 'scripts/linux/scenario-app.sh' @('positive') 'APP scenario positive UTC end:' 'R01,R02,R03,R04'
        Run-VM 'ssh-invalid-test' 'test' 'scripts/linux/scenario-ssh.sh' @('SHA256:C75zGJFh2CSyUcCcE2s1RK7rkhc00Mcmarr/VI9tmmM') 'R05 UTC end:' 'R05'
        Run-VM 'local-account' 'app' 'scripts/linux/scenario-local-account.sh' @() 'removal follows.' 'R06'
        Run-VM 'kubernetes-audit' 'app' 'scripts/linux/scenario-kubernetes.sh' @('positive') 'Kubernetes scenario positive UTC end:' 'R07,R08,R09,R10,R11'
        if(Done 'azure-management'){Write-Host 'SKIP azure-management (previous successful evidence retained)'}else{
            $start=[DateTime]::UtcNow
            try{& (Join-Path $root 'scripts/validation/scenario-azure-management.ps1');Save-Record 'azure-management' $start 'R12,R13' $true}catch{Save-Record 'azure-management' $start 'R12,R13' $false;throw}
        }
        Run-VM 'blob-operations' 'app' 'scripts/linux/verify-blob-identity.sh' @($storage) 'APP cleanup of its disposable test blob: HTTP 202' 'R14,R15'
    }
    Write-Host "`n$Mode scenario execution records:"
    $records|Format-Table Scenario,Execution,ExpectedRules,StartUTC,EndUTC -AutoSize -Wrap
    Write-Host 'Execution is not detection success. Wait for ingestion and query actual incidents.'
}finally{Pop-Location}
