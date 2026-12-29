param([switch]$EnableBlobIam,[string[]]$DetectionIds=@(),[switch]$EnableWorkbook,[switch]$EnableSoar,[switch]$EnableV2Abac,[switch]$EnableV2KeyVault,[switch]$EnableV2PolicyAudit,[switch]$EnableV2FlowStorage,[switch]$EnableV2SoarDiagnostics,[switch]$EnableV2Windows)
# Persist approved opt-ins in ignored tfvars; this script makes no Azure calls.
$ErrorActionPreference='Stop'
$root=Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
$path=Join-Path $root 'infrastructure/terraform/terraform.tfvars.json'
if(-not (Test-Path -LiteralPath $path -PathType Leaf)){throw 'Missing local tfvars.'}
$cfg=[IO.File]::ReadAllText($path)|ConvertFrom-Json
if($cfg.project_name -ne 'soc-cloud-g3'){throw 'Unexpected project.'}
if(-not $EnableBlobIam -and $DetectionIds.Count -eq 0 -and -not $EnableWorkbook -and -not $EnableSoar -and -not $EnableV2Abac -and -not $EnableV2KeyVault -and -not $EnableV2PolicyAudit -and -not $EnableV2FlowStorage -and -not $EnableV2SoarDiagnostics -and -not $EnableV2Windows){throw 'Provide an explicitly approved option.'}
if($DetectionIds.Count -gt 0){
    $check=Join-Path $root 'results/raw/kql-preflight.csv'
    if(-not (Test-Path -LiteralPath $check -PathType Leaf)){throw 'Run the KQL preflight first.'}
    $ok=@(Import-Csv -LiteralPath $check|Where-Object Query -eq 'OK'|ForEach-Object Rule)
    foreach($id in $DetectionIds){if($id -notmatch '^R(0[1-9]|1[0-7]|2[23567])$' -or $id -notin $ok){throw "Rule $id does not have a successful real preflight."}}
    $all=@(@($cfg.enabled_detection_ids)+$DetectionIds|Where-Object {$_}|Sort-Object -Unique)
    $cfg|Add-Member -MemberType NoteProperty -Name enabled_detection_ids -Value $all -Force
    Write-Host "Persisted rule IDs: $($all -join ', ')"
}
if($EnableBlobIam){$cfg|Add-Member -MemberType NoteProperty -Name enable_blob_lab_rbac -Value $true -Force;Write-Host 'Persisted approved APP container-only Blob RBAC.'}
if($EnableWorkbook){
    $check=Join-Path $root 'results/raw/workbook-preflight.csv'
    if(-not (Test-Path -LiteralPath $check -PathType Leaf)){throw 'Run the workbook KQL preflight first.'}
    $panels=@([IO.File]::ReadAllText((Join-Path $root 'dashboard/queries.json'))|ConvertFrom-Json|ForEach-Object {$_.id})
    $ok=@(Import-Csv -LiteralPath $check|Where-Object Query -eq 'OK'|ForEach-Object Panel)
    foreach($panel in $panels){if($panel -notin $ok){throw "Workbook panel $panel lacks successful KQL preflight."}}
    $cfg|Add-Member -MemberType NoteProperty -Name enable_soc_workbook -Value $true -Force
    Write-Host 'Persisted approved SOC workbook.'
}
if($EnableSoar){$cfg|Add-Member -MemberType NoteProperty -Name enable_soc_soar -Value $true -Force;Write-Host 'Persisted approved SOAR workflows.'}
if($EnableV2Abac){$cfg|Add-Member -MemberType NoteProperty -Name enable_v2_abac -Value $true -Force;Write-Host 'Persisted approved V2 ABAC container and scoped assignments.'}
if($EnableV2KeyVault){$cfg|Add-Member -MemberType NoteProperty -Name enable_v2_keyvault -Value $true -Force;Write-Host 'Persisted approved V2 Key Vault, identities and diagnostics.'}
if($EnableV2PolicyAudit){$cfg|Add-Member -MemberType NoteProperty -Name enable_v2_policy_audit -Value $true -Force;Write-Host 'Persisted approved V2 lab-only storage policies in Audit mode.'}
if($EnableV2FlowStorage){$cfg|Add-Member -MemberType NoteProperty -Name enable_v2_flow_storage -Value $true -Force;Write-Host 'Persisted approved isolated flow log storage and writer identity.'}
if($EnableV2SoarDiagnostics){$cfg|Add-Member -MemberType NoteProperty -Name enable_v2_soar_diagnostics -Value $true -Force;Write-Host 'Persisted approved SOAR diagnostics.'}
if($EnableV2Windows){
    $tf=Split-Path $path -Parent
    if(-not (Test-Path -LiteralPath (Join-Path $tf 'windows-v2.auto.tfvars.json') -PathType Leaf)){throw 'Missing private Windows options.'}
    $state=[IO.File]::ReadAllText((Join-Path $tf 'terraform.tfstate'))|ConvertFrom-Json
    $installed=@($state.resources|Where-Object {$_.name -eq 'windows_v2' -and $_.mode -eq 'managed' -and @($_.instances).Count -eq 1})
    if($installed.Count -ne 9){throw 'Windows deployment not confirmed in Terraform state; apply reviewed plan first.'}
    $cfg|Add-Member -MemberType NoteProperty -Name enable_v2_windows -Value $true -Force
    Write-Host 'Persisted approved temporary Windows endpoint.'
}
[IO.File]::WriteAllText($path,($cfg|ConvertTo-Json -Depth 10),[Text.UTF8Encoding]::new($false))
Write-Host 'Local options only. Regenerate/review any plan before applying.'
