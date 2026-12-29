# Prepare a local, non-secret app file bundle for Azure Action Run Command.
# No Azure API call and no deployment. Execute the generated script only on soc-app.
$ErrorActionPreference='Stop'
$root=Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
$files=@(
    'app/.dockerignore','app/Dockerfile','app/requirements.txt','app/server.py',
    'kubernetes/namespace.yaml','kubernetes/network-policies.yaml','kubernetes/postgres.yaml','kubernetes/web.yaml',
    'scripts/linux/deploy-app.sh','scripts/linux/forward-logs.py','scripts/linux/install-log-forwarder.sh'
)
$lines=[Collections.Generic.List[string]]::new()
$lines.Add('#!/usr/bin/env bash')
$lines.Add('set -euo pipefail')
$lines.Add('if [[ $EUID -ne 0 || $(hostname -s) != soc-app ]]; then echo "Run on soc-app as root only." >&2; exit 1; fi')
$lines.Add('umask 077')
$lines.Add('root=/opt/soccloud-lab')
$lines.Add('install -d -m 0700 "$root" "$root/app" "$root/kubernetes" "$root/scripts" "$root/scripts/linux"')
$lines.Add('tmp=$(mktemp)')
$lines.Add('trap ''rm -f -- "$tmp"'' EXIT')
foreach($file in $files){
    $source=Join-Path $root $file
    if(-not (Test-Path -LiteralPath $source -PathType Leaf)){throw "Missing application file: $file"}
    $bytes=[IO.File]::ReadAllBytes($source)
    if($file.EndsWith('.sh') -and [Text.Encoding]::UTF8.GetString($bytes).Contains("`r`n")){throw "Shell file contains CRLF: $file"}
    $base64=[Convert]::ToBase64String($bytes)
    $hash=(Get-FileHash -LiteralPath $source -Algorithm SHA256).Hash.ToLowerInvariant()
    $lines.Add(('printf ''%s'' ''{0}'' | base64 -d > "$tmp"' -f $base64))
    $lines.Add(('printf ''%s  %s\n'' ''{0}'' "$tmp" | sha256sum -c --status -' -f $hash))
    $lines.Add(('install -m 0600 "$tmp" "$root/{0}"' -f $file))
}
$lines.Add('echo "Application bundle staged: 11 files verified by SHA256. No workloads deployed."')
$dir=Join-Path $root '.tools'
New-Item -ItemType Directory -Path $dir -Force | Out-Null
$path=Join-Path $dir 'stage-app.sh'
[IO.File]::WriteAllText($path,($lines -join "`n")+"`n",[Text.UTF8Encoding]::new($false))
Write-Host 'Prepared .tools/stage-app.sh with 11 explicit non-secret files and SHA256 integrity checks. No Azure call.'
