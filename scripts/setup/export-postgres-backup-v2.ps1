param(
    [Parameter(Mandatory=$true)]
    [ValidatePattern('^/var/backups/soccloud-v2/backup-[0-9]{8}-[0-9]{6}-[A-Za-z0-9]{6}/soclab\.dump$')]
    [string]$RemoteBackup,
    [Parameter(Mandatory=$true)]
    [ValidatePattern('^[a-fA-F0-9]{64}$')]
    [string]$ExpectedSha256
)
$ErrorActionPreference='Stop'
$root=(Resolve-Path (Join-Path $PSScriptRoot '../..')).Path
$config=Join-Path $root '.ssh/config'
if(-not (Test-Path -LiteralPath $config -PathType Leaf)){throw 'Existing lab SSH config is missing. Stop; do not open any port.'}
if(-not (Get-Command ssh -ErrorAction SilentlyContinue) -or -not (Get-Command scp -ErrorAction SilentlyContinue)){throw 'OpenSSH client or scp missing.'}
# Local private folder is ignored by Git. Each run uses a new subfolder.
$tag=[Guid]::NewGuid().ToString('N')
$localDir=Join-Path $root ".tools/v2-private-backups/$tag"
$localFile=Join-Path $localDir 'soclab.dump'
$relativeFile=".tools/v2-private-backups/$tag/soclab.dump"
$remoteTemp="/home/azureuser/soclab-v2-transfer-$tag.dump"
$staged=$false
Push-Location $root
try {
    Write-Host 'Checking trusted SSH to APP through existing TEST jump host (no changes to NSG).'
    $hostName = & ssh -F $config -o StrictHostKeyChecking=yes soc-app 'hostname -s'
    if($LASTEXITCODE -ne 0 -or ([string]$hostName).Trim() -ne 'soc-app'){throw 'Existing SSH path unavailable or host not verified. Stop; do not open SSH or skip verification.'}
    New-Item -ItemType Directory -Path $localDir -Force | Out-Null
    # Copy just this known backup to a restricted, unique, temporary file.
    Write-Host 'Staging a temporary owner-only copy (0600) for azureuser.'
    $staged=$true
    & ssh -F $config -o StrictHostKeyChecking=yes soc-app "sudo -n install -m 0600 -o azureuser -g azureuser -- $RemoteBackup $remoteTemp"
    if($LASTEXITCODE -ne 0){throw 'Backup staging failed.'}
    & scp -F $config -o StrictHostKeyChecking=yes "soc-app:$remoteTemp" $relativeFile
    if($LASTEXITCODE -ne 0){throw 'SCP transfer failed; original backup remains on VM.'}
    $actual=(Get-FileHash -LiteralPath $localFile -Algorithm SHA256).Hash
    if($actual -ne $ExpectedSha256){throw 'SHA256 mismatch. Do not use this local copy.'}
    Write-Host "Independent local backup verified SHA256: PASS"
    Write-Host "Size bytes: $((Get-Item -LiteralPath $localFile).Length)"
    Write-Host "Private path: $localFile"
    Write-Host 'Original root-owned backup retained on APP; no dump content printed.'
} finally {
    if($staged) {
        & ssh -F $config -o StrictHostKeyChecking=yes soc-app "sudo -n rm -f -- $remoteTemp"
        if($LASTEXITCODE -eq 0){Write-Host 'Temporary transfer copy removed.'}
        else{Write-Warning "Cleanup could not be checked. Temporary path ONLY: $remoteTemp"}
    }
    Pop-Location
}
