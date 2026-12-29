param(
    [Parameter(Mandatory=$true)]
    [ValidatePattern('^/var/backups/soccloud-v2/backup-[0-9]{8}-[0-9]{6}-[A-Za-z0-9]{6}/soclab\.dump$')]
    [string]$RemoteBackup,
    [Parameter(Mandatory=$true)]
    [ValidatePattern('^[a-fA-F0-9]{64}$')]
    [string]$ExpectedSha256
)
# Windows PowerShell 5.1. Authorized lab APP only; no SSH, no NSG change.
$ErrorActionPreference = 'Stop'
$root = (Resolve-Path (Join-Path $PSScriptRoot '../..')).Path
$rg = 'rg-soc-cloud-g3'
$vm = 'vm-app-soc-cloud-g3'
$state = Get-Content -LiteralPath (Join-Path $root 'infrastructure/terraform/terraform.tfstate') -Raw -Encoding UTF8 | ConvertFrom-Json
$app = @($state.resources | Where-Object {$_.mode -eq 'managed' -and $_.type -eq 'azurerm_linux_virtual_machine'} | ForEach-Object {$_.instances} | Where-Object {$_.attributes.name -eq $vm})
if ($app.Count -ne 1) {throw 'Cannot identify APP in existing Terraform state.'}
$sub = ([string]$app[0].attributes.id -split '/')[2]
$active = & az account show --query id -o tsv --only-show-errors
if ($LASTEXITCODE -ne 0 -or ([string]$active).Trim() -ne $sub) {throw 'Wrong or unavailable Azure subscription.'}
$sslCommand = Get-Command openssl.exe -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
if (-not $sslCommand) {throw 'Local OpenSSL is unavailable; stop without exporting anything.'}
$ssl = $sslCommand.Source
& $ssl version
if ($LASTEXITCODE -ne 0) {throw 'Local OpenSSL cannot run.'}
$tag = [Guid]::NewGuid().ToString('N')
$localDir = Join-Path $root ".tools/v2-private-backups/$tag"
$remoteDir = "/var/backups/soccloud-v2/transfer-$tag"
$key = Join-Path $localDir 'recipient.key'
$cert = Join-Path $localDir 'recipient.pem'
$cms = Join-Path $localDir 'archive.cms'
$partial = Join-Path $localDir 'soclab.dump.partial'
$final = Join-Path $localDir 'soclab.dump'
$request = Join-Path $localDir 'request.sh'
$sslConfig = Join-Path $localDir 'recipient.cnf'
$remoteTouched = $false
$verified = $false

function Invoke-VmScript([string]$Body) {
    [IO.File]::WriteAllText($request, ($Body.Replace("`r`n", "`n") + "`n"), (New-Object Text.UTF8Encoding($false)))
    $raw = & az vm run-command invoke --subscription $sub -g $rg -n $vm --command-id RunShellScript --scripts "@$request" --query 'value[].message' -o json --only-show-errors
    if ($LASTEXITCODE -ne 0) {throw 'Azure Run Command failed; no backup is considered verified.'}
    $messages = ($raw -join "`n") | ConvertFrom-Json
    return (@($messages) -join "`n")
}

try {
    New-Item -ItemType Directory -Path $localDir -ErrorAction Stop | Out-Null
    # Isolate the newly created destination from inherited broad ACLs.
    $sid = [Security.Principal.WindowsIdentity]::GetCurrent().User
    $acl = Get-Acl -LiteralPath $localDir
    $acl.SetAccessRuleProtection($true, $false)
    $rule = New-Object Security.AccessControl.FileSystemAccessRule($sid, 'FullControl', 'ContainerInherit,ObjectInherit', 'None', 'Allow')
    $acl.SetAccessRule($rule)
    Set-Acl -LiteralPath $localDir -AclObject $acl
    Write-Host 'Generating a one-time local recipient key and public certificate.'
    # The installed Windows OpenSSL need not have a global openssl.cfg.
    [IO.File]::WriteAllText($sslConfig, "[req]`ndistinguished_name=dn`nprompt=no`n[dn]`nCN=SOC-G3-V2-Backup-Transfer`n", (New-Object Text.UTF8Encoding($false)))
    $oldErrorPreference = $ErrorActionPreference
    try {
        $ErrorActionPreference = 'Continue'
        & $ssl req -config $sslConfig -x509 -newkey rsa:3072 -sha256 -noenc -days 1 -keyout $key -out $cert 2>$null
        $keyExit = $LASTEXITCODE
    } finally {$ErrorActionPreference = $oldErrorPreference}
    if ($keyExit -ne 0 -or -not (Test-Path -LiteralPath $cert) -or -not (Test-Path -LiteralPath $key)) {throw 'Local key generation failed.'}
    $pem = [IO.File]::ReadAllText($cert).Trim()
    if ($pem -notmatch '^-----BEGIN CERTIFICATE-----[\s\S]+-----END CERTIFICATE-----$') {throw 'Invalid public certificate.'}
    $stage = @'
#!/usr/bin/env bash
set -Eeuo pipefail
[[ $EUID -eq 0 && $(hostname -s) == soc-app ]]
umask 077
src='__SOURCE__'
dir='__DIR__'
[[ -f "$src" && ! -L "$src" && $(stat -c %u "$src") == 0 && $(stat -c %a "$src") == 600 ]]
size=$(stat -c %s "$src")
[[ $size -gt 0 && $size -le 16000 ]]
[[ $(sha256sum "$src" | cut -d ' ' -f1) == '__HASH__' ]]
mkdir -m 0700 -- "$dir"
cat > "$dir/recipient.pem" <<'PUBLIC_CERT'
__CERT__
PUBLIC_CERT
openssl cms -encrypt -binary -aes-256-cbc -in "$src" -outform DER -out "$dir/archive.cms" "$dir/recipient.pem"
base64 -w 3000 "$dir/archive.cms" > "$dir/parts.txt"
printf 'SOC_CMS_COUNT=%s\n' "$(wc -l < "$dir/parts.txt")"
printf 'SOC_CMS_PART_1=%s\n' "$(sed -n '1p' "$dir/parts.txt")"
'@
    $stage = $stage.Replace('__SOURCE__',$RemoteBackup).Replace('__DIR__',$remoteDir).Replace('__HASH__',$ExpectedSha256.ToLowerInvariant()).Replace('__CERT__',$pem)
    Write-Host 'Checking the original SHA256 on APP and encrypting the archive before transfer.'
    $remoteTouched = $true
    $response = Invoke-VmScript $stage
    $countMatch = [regex]::Match($response, '(?m)^SOC_CMS_COUNT=\s*(\d+)\s*$')
    if (-not $countMatch.Success) {throw 'Encryption stage did not return a valid part count. Check APP, OpenSSL and backup path.'}
    $count = [int]$countMatch.Groups[1].Value
    if ($count -lt 1 -or $count -gt 12) {throw 'Invalid encrypted archive part count.'}
    $parts = @()
    for ($i=1; $i -le $count; $i++) {
        if ($i -gt 1) {
            $fetch = @'
#!/usr/bin/env bash
set -Eeuo pipefail
[[ $EUID -eq 0 && $(hostname -s) == soc-app ]]
dir='__DIR__'
part=$(sed -n '__INDEX__p' "$dir/parts.txt")
[[ -n "$part" ]]
printf 'SOC_CMS_PART___INDEX__=%s\n' "$part"
'@
            $response = Invoke-VmScript ($fetch.Replace('__DIR__',$remoteDir).Replace('__INDEX__',[string]$i))
        }
        $m = [regex]::Match($response, ('(?m)^SOC_CMS_PART_' + $i + '=([A-Za-z0-9+/=]{1,3000})\r?$'))
        if (-not $m.Success) {throw "Missing or truncated encrypted part $i."}
        $parts += $m.Groups[1].Value
        Write-Host "Encrypted part $i/$count received."
    }
    [IO.File]::WriteAllBytes($cms, [Convert]::FromBase64String(($parts -join '')))
    & $ssl cms -decrypt -binary -inform DER -in $cms -recip $cert -inkey $key -out $partial
    if ($LASTEXITCODE -ne 0) {throw 'Local decryption failed.'}
    $actual = (Get-FileHash -LiteralPath $partial -Algorithm SHA256).Hash
    if ($actual -ne $ExpectedSha256) {throw 'SHA256 differs: backup is NOT verified.'}
    Move-Item -LiteralPath $partial -Destination $final -ErrorAction Stop
    $verified = $true
    Write-Host 'Independent local backup verified SHA256: PASS'
    Write-Host "Size bytes: $((Get-Item -LiteralPath $final).Length)"
    Write-Host "Private path: $final"
    Write-Host 'Original backup retained on APP; no plaintext archive or private key sent through Azure.'
} finally {
    if ($remoteTouched) {
        try {
            $cleanup = @'
#!/usr/bin/env bash
set -Eeuo pipefail
[[ $EUID -eq 0 && $(hostname -s) == soc-app ]]
dir='__DIR__'
if [[ -d "$dir" && ! -L "$dir" ]]; then
    rm -f -- "$dir/recipient.pem" "$dir/archive.cms" "$dir/parts.txt"
    rmdir -- "$dir"
fi
[[ ! -e "$dir" ]]
echo SOC_CMS_CLEANUP=OK
'@
            $result = Invoke-VmScript ($cleanup.Replace('__DIR__',$remoteDir))
            if ($result -notmatch 'SOC_CMS_CLEANUP=OK') {throw 'No cleanup confirmation.'}
            Write-Host 'Encrypted temporary transfer files removed from APP.'
        } catch {Write-Warning "Remote cleanup not confirmed; temporary path ONLY: $remoteDir"}
    }
    foreach ($file in @($key,$cert,$cms,$request,$partial,$sslConfig)) {
        if (Test-Path -LiteralPath $file -PathType Leaf) {
            Remove-Item -LiteralPath $file -Force -ErrorAction Continue
        }
    }
    if (-not $verified) {Write-Warning 'Independent backup not validated. Original APP archive was not deleted.'}
}
