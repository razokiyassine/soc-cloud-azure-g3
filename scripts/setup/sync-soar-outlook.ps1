param()
# Read-only ARM inspection. No API connection secrets, tokens or email values are printed.
$ErrorActionPreference='Stop'
$root=Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
$vars=Join-Path $root 'infrastructure/terraform/terraform.tfvars.json'
if(!(Test-Path -LiteralPath $vars -PathType Leaf)){throw 'Local Terraform configuration unavailable.'}
$cfg=[IO.File]::ReadAllText($vars)|ConvertFrom-Json
if($cfg.project_name -ne 'soc-cloud-g3' -or -not $cfg.enable_soc_soar){throw 'Expected deployed lab SOAR option.'}
$rg='rg-soc-cloud-g3'
$name='la-soc-cloud-g3-notify'
# Only ASCII subscription ID/token pass through Azure CLI stdout. Fetch the
# workflow's original HTTP response bytes directly from ARM, instead of
# letting the PowerShell 5.1 native command pipeline transcode JSON.
$subscription=([string](& az account show --query id -o tsv --only-show-errors)).Trim()
if($LASTEXITCODE -ne 0 -or $subscription -notmatch '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$'){throw 'Cannot resolve active Azure subscription.'}
$resourceId="/subscriptions/$subscription/resourceGroups/$rg/providers/Microsoft.Logic/workflows/$name"
$uri="https://management.azure.com${resourceId}?api-version=2016-06-01"
$token=$null
$headers=$null
try{
 $token=([string](& az account get-access-token --resource 'https://management.azure.com/' --query accessToken -o tsv --only-show-errors)).Trim()
 if($LASTEXITCODE -ne 0 -or $token.Length -lt 100 -or $token -notmatch '^[A-Za-z0-9._-]+$'){throw 'Cannot obtain ARM access token.'}
 $headers=@{Authorization="Bearer $token";Accept='application/json'}
 $response=Invoke-WebRequest -Uri $uri -Method Get -Headers $headers -UseBasicParsing -MaximumRedirection 0 -TimeoutSec 60
 if([int]$response.StatusCode -ne 200){throw 'Unexpected ARM status.'}
 $utf8=[Text.UTF8Encoding]::new($false,$true)
 $raw=$utf8.GetString($response.RawContentStream.ToArray()).TrimStart([char]0xFEFF)
 $wf=$raw|ConvertFrom-Json
}catch{
 throw 'Cannot retrieve or decode the deployed workflow directly from ARM. No configuration written. Verify Azure login and subscription.'
}finally{
 if($null -ne $headers){$headers.Clear()}
 $token=$null
 $response=$null
 $raw=$null
}
if($wf.name -ne $name -or $wf.id -ne $resourceId){throw 'Unexpected workflow.'}
$actions=$wf.properties.definition.actions.Handle_incident.actions.Lab_incident_only.actions
if(!$actions.Notification_summary -or !$actions.Record_notification){throw 'Expected original lab notification steps missing.'}
$candidates=@($actions.PSObject.Properties|Where-Object {$_.Value.type -eq 'ApiConnection'})
if($candidates.Count -ne 1){throw 'Expected one additional managed Outlook action; no config changed.'}
$actionName=[string]$candidates[0].Name
$action=$candidates[0].Value
if($actionName -notmatch '^[A-Za-z0-9_().-]{1,80}$'){throw 'Unexpected action name.'}
if($action.inputs.method -ne 'post' -or $action.inputs.path -ne '/v2/Mail' -or @($action.runAfter.Record_notification) -notcontains 'Succeeded'){throw 'Unexpected Outlook send operation or dependency.'}
$recipient=[string]$action.inputs.body.To
if($recipient -notmatch '^[^\s@;,]+@[^\s@;,]+\.[^\s@;,]+$'){throw 'Expected exactly one authorized email recipient.'}
if([string]$action.inputs.body.Body -notmatch 'Notification_summary'){throw 'Email body is not bound to the incident summary.'}
if(([string]$action.inputs.body.Subject + [string]$action.inputs.body.Body) -match '[\u2500-\u257F\uFFFD]'){throw 'Accented text appears corrupted; no configuration written.'}
foreach($field in @('Cc','Bcc','Attachments','From')){if($action.inputs.body.PSObject.Properties[$field] -and $action.inputs.body.$field){throw 'Unexpected extra email destination or attachment.'}}
$connectionDef=$wf.properties.definition.parameters.'$connections'
$connectionValue=$wf.properties.parameters.'$connections'.value
if(!$connectionDef -or !$connectionValue -or $connectionDef.type -ne 'Object'){throw 'Workflow connection schema missing.'}
$connectionEntries=@($connectionValue.PSObject.Properties)
if($connectionEntries.Count -ne 1){throw 'Expected exactly one Outlook connection.'}
$conn=$connectionEntries[0].Value
$subscriptionId=($wf.id -split '/')[2]
if($conn.id -notlike "/subscriptions/$subscriptionId/providers/Microsoft.Web/locations/*/managedApis/office365" -or $conn.connectionId -notlike "/subscriptions/$subscriptionId/resourceGroups/$rg/providers/Microsoft.Web/connections/*"){throw 'Outlook API connection is not scoped to the lab.'}
if([string]$action.inputs.host.connection.name -notlike '*$connections*'){throw 'Expected an indirect connection reference, not embedded credentials.'}
$cfg|Add-Member -MemberType NoteProperty -Name soar_outlook -Value ([ordered]@{
 action_name=$actionName
 action_json=($action|ConvertTo-Json -Depth 30 -Compress)
 connection_json=($connectionValue|ConvertTo-Json -Depth 20 -Compress)
 definition_json=($connectionDef|ConvertTo-Json -Depth 20 -Compress)
}) -Force
[IO.File]::WriteAllText($vars,($cfg|ConvertTo-Json -Depth 30),[Text.UTF8Encoding]::new($false))
Write-Host 'Outlook action and scoped connection references persisted to ignored tfvars. No secrets printed.'
Write-Host 'No Azure resources modified. Review a fresh Terraform plan; DO NOT APPLY if the working email action is removed or replaced.'
