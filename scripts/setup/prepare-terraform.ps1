param(
  [Parameter(Mandatory)][ValidateSet('italynorth','norwayeast')][string]$Region,
  [ValidatePattern('^Standard_[A-Za-z0-9_]+$')][string]$AppSku = 'Standard_B2as_v2',
  [ValidatePattern('^Standard_[A-Za-z0-9_]+$')][string]$TestSku = 'Standard_B2als_v2',
  [switch]$IncludeMonitoringStorage,
  [switch]$IncludeActivityLog,
  [string]$AdminIp,
  [string]$PublicKeyPath = (Join-Path $HOME '.ssh\cloud-v2-lab.pub')
)
# Creates ignored local Terraform configuration for a PLAN ONLY.
# No Azure write, terraform apply, private key read, or automatic external IP lookup.
$ErrorActionPreference = 'Stop'
function Read-AzText([string[]]$Arguments) {
    $raw = & az @Arguments --only-show-errors -o tsv
    if ($LASTEXITCODE -ne 0) { throw ('Azure CLI query failed: ' + ($Arguments -join ' ')) }
    foreach ($line in $raw) { if ($line) { $line } }
}
$accountName = Read-AzText @('account','show','--query','name')
$state = Read-AzText @('account','show','--query','state')
if ($accountName -ne 'Azure for Students' -or $state -ne 'Enabled') { throw 'Active subscription must be Azure for Students / Enabled.' }
Write-Host "Subscription: $accountName ($state)"
if ($IncludeActivityLog -and -not $IncludeMonitoringStorage) { throw 'Activity export requires the monitoring workspace. Scope is the whole subscription; explicit owner approval is required.' }
$providers = @('Microsoft.Compute','Microsoft.Network')
if ($IncludeMonitoringStorage) { $providers += @('Microsoft.Storage','Microsoft.OperationalInsights','Microsoft.Insights','Microsoft.SecurityInsights','Microsoft.OperationsManagement') }
foreach ($provider in $providers) {
    $status = Read-AzText @('provider','show','--namespace',$provider,'--query','registrationState')
    Write-Host "$provider : $status"
    if ($status -ne 'Registered') { throw "Provider $provider is not Registered. Re-run later or prepare a core-only plan." }
}
if (-not (Test-Path -LiteralPath $PublicKeyPath -PathType Leaf)) { throw 'SSH public key file not found. Generate the key first.' }
# Ensure we never read a private identity file by design.
if ([IO.Path]::GetExtension($PublicKeyPath) -ne '.pub') { throw 'Use the .pub file only.' }
$publicKey = (Get-Content -LiteralPath $PublicKeyPath -Raw).Trim()
if ($publicKey -notmatch '^ssh-rsa\s+[A-Za-z0-9+/=]+(\s|$)') { throw 'Expected an OpenSSH RSA PUBLIC key.' }
if (-not $AdminIp) { $AdminIp = Read-Host 'Enter your CURRENT public IPv4 only, without /32 (not an IP like 192.168.x.x)' }
$parsed = $null
if ($AdminIp -notmatch '^([0-9]{1,3}\.){3}[0-9]{1,3}$' -or -not [Net.IPAddress]::TryParse($AdminIp,[ref]$parsed) -or $parsed.AddressFamily -ne [Net.Sockets.AddressFamily]::InterNetwork) { throw 'Invalid IPv4 address.' }
$b = $parsed.GetAddressBytes()
if ($b[0] -in @(0,10,127,169,224,225,226,227,228,229,230,231,232,233,234,235,236,237,238,239,240,241,242,243,244,245,246,247,248,249,250,251,252,253,254,255) -or ($b[0] -eq 172 -and $b[1] -ge 16 -and $b[1] -le 31) -or ($b[0] -eq 192 -and $b[1] -eq 168) -or ($b[0] -eq 100 -and $b[1] -ge 64 -and $b[1] -le 127) -or $AdminIp -match '^(192\.0\.2\.|198\.51\.100\.|203\.0\.113\.)') { throw 'A real public IPv4 is required.' }
$versions = @(Read-AzText @('vm','image','list','--location',$Region,'--publisher','Canonical','--offer','0001-com-ubuntu-server-jammy','--sku','22_04-lts-gen2','--all','--query','[].version')) | Where-Object { $_ -match '^\d+\.\d+\.\d+(\.\d+)?$' }
$imageVersion = $versions | Sort-Object { [version]$_ } -Descending | Select-Object -First 1
if (-not $imageVersion) { throw 'No Ubuntu 22.04 Gen2 image version verified in that region.' }
$root = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
$tfDir = Join-Path $root 'infrastructure\terraform'
$path = Join-Path $tfDir 'terraform.tfvars.json'
# Avoid overwriting configuration/state or accidental reuse with another lab.
if (Test-Path -LiteralPath $path) { throw "Existing local configuration found: $path. Do not overwrite; review it first." }
if (Test-Path -LiteralPath (Join-Path $tfDir 'terraform.tfvars')) { throw 'Existing terraform.tfvars found; review it before creating a second file.' }
$config = [ordered]@{
    location = $Region; admin_cidr = "$AdminIp/32"; project_name = 'soc-cloud-g3'; owner = 'emsi-g3'
    enable_compute = $true; app_vm_size = $AppSku; test_vm_size = $TestSku; ubuntu_image_version = $imageVersion; admin_ssh_public_key = $publicKey
    enable_monitoring = [bool]$IncludeMonitoringStorage; enable_sentinel = [bool]$IncludeMonitoringStorage; enable_storage = [bool]$IncludeMonitoringStorage
    enable_activity_log_export = [bool]$IncludeActivityLog; daily_log_cap_gb = 1
}
[IO.File]::WriteAllText($path, ($config | ConvertTo-Json -Depth 5), [Text.UTF8Encoding]::new($false))
Write-Host "Region: $Region | APP: $AppSku | TEST: $TestSku | Ubuntu image: $imageVersion"
Write-Host 'SSH public key: loaded locally; administrator /32 configured (not printed).'
Write-Host "Monitoring/Sentinel/Blob in proposed plan: $([bool]$IncludeMonitoringStorage)"
Write-Host "Subscription Activity Log in proposed plan: $([bool]$IncludeActivityLog)"
Write-Host 'Wrote ignored infrastructure/terraform/terraform.tfvars.json. No cloud resource created.'
Write-Host 'Next: set ARM_SUBSCRIPTION_ID, run terraform validate and terraform plan -out=tfplan; DO NOT APPLY without explicit approval.'
