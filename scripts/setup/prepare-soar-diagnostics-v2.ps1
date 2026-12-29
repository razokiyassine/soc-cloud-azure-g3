# Preview only: workflow diagnostic settings, no workflow/action/connection changes.
$ErrorActionPreference='Stop'
$root=(Resolve-Path (Join-Path $PSScriptRoot '../..')).Path
$tf=Join-Path $root 'infrastructure/terraform'
$state=[IO.File]::ReadAllText((Join-Path $tf 'terraform.tfstate'))|ConvertFrom-Json
$rg=@($state.resources|Where-Object {$_.type -eq 'azurerm_resource_group' -and $_.name -eq 'lab'}|ForEach-Object {$_.instances})
if($rg.Count -ne 1 -or $rg[0].attributes.name -ne 'rg-soc-cloud-g3'){throw 'Incorrect lab scope'}
$rgId=[string]$rg[0].attributes.id
$law=@($state.resources|Where-Object {$_.type -eq 'azurerm_log_analytics_workspace' -and $_.name -eq 'soc'}|ForEach-Object {$_.instances})
if($law.Count -ne 1 -or $law[0].attributes.name -ne 'law-soc-cloud-g3-00000000'){throw 'Incorrect workspace.'}
$workspaceId=[string]$law[0].attributes.id
if($workspaceId -ne "$rgId/providers/Microsoft.OperationalInsights/workspaces/law-soc-cloud-g3-00000000"){throw 'Incorrect workspace scope.'}
$sub=($rgId -split '/')[2]
$active=& az account show --query id -o tsv --only-show-errors
if($LASTEXITCODE -ne 0 -or $active -ne $sub){throw 'Wrong subscription.'}
function Read-AzJson([string[]]$argsList){
  $raw=& az @argsList -o json --only-show-errors
  if($LASTEXITCODE -ne 0 -or -not $raw){throw 'Azure read failed.'}
  ConvertFrom-Json -InputObject ($raw -join "`n")
}
$keys=@('notify','ticket','containment')
foreach($key in $keys){
  $name="la-soc-cloud-g3-$key"
  $id="$rgId/providers/Microsoft.Logic/workflows/$name"
  $wf=Read-AzJson @('resource','show','--ids',$id,'--api-version','2016-06-01')
  if($wf.id -ne $id -or $wf.properties.state -ne 'Enabled'){throw "Workflow $key not verified."}
  $def=$wf.properties.definition|ConvertTo-Json -Depth 100 -Compress
  if(-not $wf.properties.definition -or $def -match '"trackedProperties"\s*:'){throw "Review workflow $key tracked properties before log export. No change."}
  $cats=Read-AzJson @('monitor','diagnostic-settings','categories','list','--resource',$id)
  $catItems=if($cats.PSObject.Properties.Name -contains 'value'){@($cats.value)}else{@($cats)}
  if(@($catItems|Where-Object {$_.name -eq 'WorkflowRuntime'}).Count -ne 1){throw "WorkflowRuntime unavailable on $key."}
  $existing=Read-AzJson @('monitor','diagnostic-settings','list','--resource',$id)
  $settings=if($existing.PSObject.Properties.Name -contains 'value'){@($existing.value|Where-Object {$_})}else{@($existing|Where-Object {$_})}
  if($settings.Count){throw "Existing diagnostic settings on $key, review before adding another."}
  Write-Host "$key : WorkflowRuntime available, no existing diagnostics or tracked properties."
}
$env:ARM_SUBSCRIPTION_ID=$sub
Push-Location $tf
try{
  $plan='tfplan-v2-soar-diagnostics-isolated-'+[guid]::NewGuid().ToString('N').Substring(0,8)
  & terraform plan '-var=enable_v2_soar_diagnostics=true' '-target=azurerm_monitor_diagnostic_setting.soar_v2' "-out=$plan"
  if($LASTEXITCODE -ne 0){throw 'Plan failed. Do not apply.'}
  $raw=& terraform show -json $plan
  if($LASTEXITCODE -ne 0){throw 'Plan inspection failed.'}
  $p=($raw -join "`n")|ConvertFrom-Json
  $changes=@($p.resource_changes|Where-Object {$_.mode -eq 'managed' -and ($_.change.actions -join ',') -ne 'no-op'})
  $expected=@($keys|ForEach-Object {'azurerm_monitor_diagnostic_setting.soar_v2["'+$_+'"]'})
  if($p.errored -or -not $p.applyable -or $changes.Count -ne 3 -or @($changes|Where-Object {$_.address -notin $expected -or ($_.change.actions -join ',') -ne 'create'}).Count){throw 'Unexpected changes. DO NOT APPLY.'}
  foreach($change in $changes){
    $a=$change.change.after
    $key=[string]$change.index
    if($key -notin $keys -or $a.target_resource_id -ne "$rgId/providers/Microsoft.Logic/workflows/la-soc-cloud-g3-$key" -or $a.name -ne "diag-soc-cloud-g3-v2-$key" -or $a.log_analytics_workspace_id -ne $workspaceId -or @($a.enabled_log).Count -ne 1 -or $a.enabled_log[0].category -ne 'WorkflowRuntime'){throw 'Wrong target, destination or log categories. DO NOT APPLY.'}
  }
  Write-Host 'Verified: 3 new WorkflowRuntime diagnostic settings only; no workflow, Outlook, NSG or IAM change.'
  Write-Host 'Preview only. Log ingestion can incur costs; review before approval.'
  Write-Host "Verified plan file: $plan"
  Write-Host ('After approval, from infrastructure/terraform: terraform apply "'+$plan+'"')
}finally{Pop-Location}
