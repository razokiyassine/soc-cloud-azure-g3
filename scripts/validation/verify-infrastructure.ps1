# Read-only checks AFTER approved Terraform apply. No credentials/IPs printed.
param([string]$ResourceGroup = 'rg-soc-cloud-g3')
$ErrorActionPreference = 'Stop'
function Run-Az([string[]]$Arguments) {
    & az @Arguments --only-show-errors
    if ($LASTEXITCODE -ne 0) { throw ('Azure CLI check failed: ' + ($Arguments -join ' ')) }
}
$account = & az account show --query name -o tsv
if ($LASTEXITCODE -ne 0 -or $account -ne 'Azure for Students') { throw 'Azure for Students subscription must be active.' }
$exists = & az group exists --name $ResourceGroup -o tsv
if ($LASTEXITCODE -ne 0 -or $exists -ne 'true') { throw 'Resource group not found. Complete the approved apply first.' }
Write-Host "--- Lab resource inventory ($ResourceGroup) ---"
Run-Az @('resource','list','--resource-group',$ResourceGroup,'--query','[].{Name:name,Type:type,Location:location}','-o','table')
Write-Host "`n--- VM status (direct checks, without slow IP enrichment) ---"
foreach ($role in @('app','test')) {
    $vm = "vm-$role-soc-cloud-g3"
    Write-Host "`n--- $vm ---"
    Run-Az @('vm','show','--resource-group',$ResourceGroup,'--name',$vm,'--query','{Name:name,Size:hardwareProfile.vmSize,Provisioning:provisioningState}','-o','table')
    Run-Az @('vm','get-instance-view','--resource-group',$ResourceGroup,'--name',$vm,'--query','instanceView.statuses[].{Code:code,Status:displayStatus}','-o','table')
    Write-Host "`n--- $vm extension provisioning ---"
    Run-Az @('vm','extension','list','--resource-group',$ResourceGroup,'--vm-name',$vm,'--query','[].{Name:name,State:provisioningState,Publisher:publisher}','-o','table')
}
Write-Host "`n--- Central workspace ---"
Run-Az @('monitor','log-analytics','workspace','list','--resource-group',$ResourceGroup,'--query','[].{Name:name,State:provisioningState,RetentionDays:retentionInDays}','-o','table')
Write-Host "`n--- Storage account security ---"
Run-Az @('storage','account','list','--resource-group',$ResourceGroup,'--query','[].{Name:name,State:provisioningState,HTTPS:enableHttpsTrafficOnly,PublicBlob:allowBlobPublicAccess,SharedKey:allowSharedKeyAccess,DefaultNetwork:networkRuleSet.defaultAction}','-o','table')
Write-Host 'Inventory checked. Provisioning success is not proof of Syslog ingestion, connectivity, or Sentinel incidents; those need separate functional tests.'
