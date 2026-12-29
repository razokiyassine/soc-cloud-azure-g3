param([string]$AdminIp,[switch]$AfterDeployment)
# Updates the one administrator /32 in existing ignored tfvars only. No Azure write.
$ErrorActionPreference = 'Stop'
$root = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
$tfDir = Join-Path $root 'infrastructure\terraform'
$path = Join-Path $tfDir 'terraform.tfvars.json'
if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { throw 'Run prepare-terraform.ps1 first.' }
$existingPlans = @(Get-ChildItem -LiteralPath $tfDir -File -Filter 'tfplan*')
if ($existingPlans.Count -gt 0) {
    if (-not $AfterDeployment) { throw 'A saved plan exists. Do not reuse a plan after changing its variables. Review/regenerate it first.' }
    if (-not (Test-Path -LiteralPath (Join-Path $tfDir 'terraform.tfstate') -PathType Leaf)) { throw 'No deployed state found. Refusing post-deployment IP update.' }
    if (Test-Path -LiteralPath (Join-Path $tfDir '.terraform.tfstate.lock.info')) { throw 'Terraform state is locked; wait for current operation to finish.' }
    Write-Host 'Post-deployment IP update: all earlier plans must be considered obsolete. Generate a NEW plan named tfplan-admin-ssh.'
}
if (-not $AdminIp) {
    Write-Host 'Checking current public IPv4 via api.ipify.org (public IP only, not credentials).'
    $AdminIp = ([string](Invoke-RestMethod -Uri 'https://api.ipify.org' -TimeoutSec 15)).Trim()
}
$parsed = $null
if ($AdminIp -notmatch '^([0-9]{1,3}\.){3}[0-9]{1,3}$' -or -not [Net.IPAddress]::TryParse($AdminIp,[ref]$parsed) -or $parsed.AddressFamily -ne [Net.Sockets.AddressFamily]::InterNetwork) { throw 'Invalid IPv4.' }
$b = $parsed.GetAddressBytes()
if ($b[0] -in @(0,10,127) -or $b[0] -ge 224 -or ($b[0] -eq 169 -and $b[1] -eq 254) -or ($b[0] -eq 172 -and $b[1] -ge 16 -and $b[1] -le 31) -or ($b[0] -eq 192 -and $b[1] -eq 168) -or ($b[0] -eq 100 -and $b[1] -ge 64 -and $b[1] -le 127) -or $AdminIp -match '^(192\.0\.2\.|198\.51\.100\.|203\.0\.113\.)') { throw 'A real public IPv4 is required.' }
$config = Get-Content -LiteralPath $path -Raw | ConvertFrom-Json
if ($config.project_name -ne 'soc-cloud-g3' -or -not $config.admin_cidr) { throw 'Unexpected configuration. Stop and review the target file.' }
$newCidr = "$AdminIp/32"
if ($config.admin_cidr -eq $newCidr) { Write-Host 'Administrator IPv4 is already current. No changes made.'; exit 0 }
$config.admin_cidr = $newCidr
[IO.File]::WriteAllText($path, ($config | ConvertTo-Json -Depth 10), [Text.UTF8Encoding]::new($false))
Write-Host 'Updated ONLY admin_cidr in ignored terraform.tfvars.json to current public IPv4 /32. (Address not printed.)'
Write-Host 'No resources deployed or changed.'
