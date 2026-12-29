# Preview only: preserve V1, create the two cloud management detection candidates.
$ErrorActionPreference='Stop'
$root=(Resolve-Path (Join-Path $PSScriptRoot '../..')).Path
$tf=Join-Path $root 'infrastructure/terraform'
$cfg=[IO.File]::ReadAllText((Join-Path $tf 'terraform.tfvars.json'))|ConvertFrom-Json
$state=[IO.File]::ReadAllText((Join-Path $tf 'terraform.tfstate'))|ConvertFrom-Json
$rg=@($state.resources|Where-Object {$_.type -eq 'azurerm_resource_group' -and $_.name -eq 'lab'}|ForEach-Object {$_.instances})
if($rg.Count -ne 1 -or $rg[0].attributes.name -ne 'rg-soc-cloud-g3' -or $cfg.project_name -ne 'soc-cloud-g3'){throw 'Wrong lab configuration.'}
$sub=($rg[0].attributes.id -split '/')[2]
$active=& az account show --query id -o tsv --only-show-errors
if($LASTEXITCODE -ne 0 -or $active -ne $sub){throw 'Wrong subscription.'}
$ids=@('R16','R17')
$all=@(@($cfg.enabled_detection_ids)+$ids|Sort-Object -Unique)
$v1=@(1..15|ForEach-Object {'R{0:00}' -f $_})+@('R22','R23')
if(@($v1|Where-Object {$_ -notin $all}).Count){throw 'Not all V1 and endpoint rules are persisted; stop.'}
$check=Join-Path $root 'results/raw/kql-preflight.csv'
if(-not (Test-Path $check)){throw 'Run new KQL preflight first.'}
$rows=@(Import-Csv $check)
foreach($id in $ids){if(@($rows|Where-Object {$_.Rule -eq $id -and $_.Query -eq 'OK'}).Count -ne 1){throw "Rule $id needs successful real KQL preflight."}}
$temp=Join-Path $root '.tools/v2-cloud-rules-plan.tfvars.json'
[IO.Directory]::CreateDirectory((Split-Path $temp -Parent))|Out-Null
[IO.File]::WriteAllText($temp,(@{enabled_detection_ids=$all}|ConvertTo-Json -Compress),[Text.UTF8Encoding]::new($false))
$env:ARM_SUBSCRIPTION_ID=$sub
Push-Location $tf
try{
  & terraform plan "-var-file=$temp" '-target=azurerm_sentinel_alert_rule_scheduled.lab' '-out=tfplan-v2-cloud-rules'
  if($LASTEXITCODE -ne 0){throw 'Plan failed; do not apply.'}
  $raw=& terraform show -json tfplan-v2-cloud-rules
  if($LASTEXITCODE -ne 0){throw 'Plan inspection failed.'}
  $plan=($raw -join "`n")|ConvertFrom-Json
  $expected=@('azurerm_sentinel_alert_rule_scheduled.lab["R16"]','azurerm_sentinel_alert_rule_scheduled.lab["R17"]')
  $changes=@($plan.resource_changes|Where-Object {$_.mode -eq 'managed' -and ($_.change.actions -join ',') -ne 'no-op'})
  if($plan.errored -or -not $plan.applyable -or $changes.Count -ne 2 -or @($changes|Where-Object {$_.address -notin $expected -or ($_.change.actions -join ',') -ne 'create'}).Count){throw 'Unexpected plan changes; DO NOT APPLY.'}
  $changes|ForEach-Object {[pscustomobject]@{Address=$_.address;Action=($_.change.actions -join ',')}}|Format-Table -AutoSize
  Write-Host 'Verified: exactly 2 new rules, no other managed-resource modification or destruction. Preview only.'
}finally{Pop-Location}