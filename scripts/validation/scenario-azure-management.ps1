# Explicitly authorized, temporary lab-only Azure changes. No additional effective grants.
$ErrorActionPreference='Stop'
$rg='rg-soc-cloud-g3';$nsg='nsg-app-soc-cloud-g3';$rule='soc-detection-test-'+([Guid]::NewGuid().ToString('N').Substring(0,8))
$vm=az vm show -g $rg -n vm-app-soc-cloud-g3 -o json|ConvertFrom-Json
if($LASTEXITCODE -ne 0 -or -not $vm.identity.principalId){throw 'Missing APP managed identity.'}
$storage=az storage account list -g $rg -o json|ConvertFrom-Json
if($LASTEXITCODE -ne 0 -or @($storage).Count -ne 1){throw 'Unexpected storage account inventory.'}
$scope=$storage[0].id+'/blobServices/default/containers/lab-data'
$principal=$vm.identity.principalId
$existing=az role assignment list --scope $scope --fill-principal-name false -o json|ConvertFrom-Json
if($LASTEXITCODE -ne 0){throw 'Cannot inspect existing grants.'}
$matches=@($existing|Where-Object {$_.principalId -eq $principal -and $_.scope -eq $scope})
if(-not @($matches|Where-Object roleDefinitionName -eq 'Storage Blob Data Contributor').Count){throw 'Required existing contributor grant not found. Refusing additional role.'}
if(@($matches|Where-Object roleDefinitionName -eq 'Storage Blob Data Reader').Count){throw 'A reader grant already exists; refusing to create/delete it.'}
$rules=az network nsg rule list -g $rg --nsg-name $nsg -o json|ConvertFrom-Json
if($LASTEXITCODE -ne 0 -or @($rules|Where-Object {$_.priority -eq 3900 -or $_.name -eq $rule}).Count){throw 'NSG test priority or name unavailable.'}
Write-Host ('R12/R13 start UTC: '+[DateTime]::UtcNow.ToString('o'))
$grantId=$null;$ruleCreated=$false
try{
    $created=az role assignment create --assignee-object-id $principal --assignee-principal-type ServicePrincipal --role 'Storage Blob Data Reader' --scope $scope --only-show-errors -o json|ConvertFrom-Json
    if($LASTEXITCODE -ne 0 -or -not $created.id){throw 'Temporary Reader assignment failed.'}
    $grantId=$created.id
    Write-Host 'R12: redundant Reader role created only on lab-data (existing Contributor unchanged).'
    az role assignment delete --ids $grantId --only-show-errors
    if($LASTEXITCODE -ne 0){throw 'Temporary Reader cleanup failed; stop.'}
    $grantId=$null;Write-Host 'R12: temporary assignment removed.'
    az network nsg rule create -g $rg --nsg-name $nsg -n $rule --priority 3900 --direction Inbound --access Deny --protocol Tcp --source-address-prefixes '10.42.20.4/32' --source-port-ranges '*' --destination-address-prefixes '10.42.10.4/32' --destination-port-ranges 65534 --only-show-errors -o none
    if($LASTEXITCODE -ne 0){throw 'Temporary Deny rule failed.'}
    $ruleCreated=$true;Write-Host 'R13: temporary Deny TCP/65534 created (no access opened).'
    az network nsg rule delete -g $rg --nsg-name $nsg -n $rule --only-show-errors
    if($LASTEXITCODE -ne 0){throw 'Temporary NSG rule cleanup failed; stop.'}
    $ruleCreated=$false;Write-Host 'R13: temporary NSG rule removed.'
}finally{
    if($grantId){az role assignment delete --ids $grantId --only-show-errors; if($LASTEXITCODE -ne 0){Write-Warning 'Temporary redundant grant cleanup failed; inspect.'}}
    if($ruleCreated){az network nsg rule delete -g $rg --nsg-name $nsg -n $rule --only-show-errors; if($LASTEXITCODE -ne 0){Write-Warning 'Temporary Deny rule cleanup failed; inspect.'}}
    Write-Host ('R12/R13 end UTC: '+[DateTime]::UtcNow.ToString('o'))
}
