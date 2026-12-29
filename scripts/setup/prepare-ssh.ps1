# Creates a lab-only SSH client config; never reads or transfers the private key.
$ErrorActionPreference='Stop'
$root=Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
$key=Join-Path $HOME '.ssh\cloud-v2-lab'
if(-not (Test-Path -LiteralPath $key -PathType Leaf)){throw 'Lab private key missing on this PC.'}
$active=& az account show --query name -o tsv
if($LASTEXITCODE -ne 0 -or $active -ne 'Azure for Students'){throw 'Wrong subscription.'}
$ip=& az network public-ip show --resource-group rg-soc-cloud-g3 --name pip-test-soc-cloud-g3 --query ipAddress -o tsv
if($LASTEXITCODE -ne 0 -or $ip -notmatch '^([0-9]{1,3}\.){3}[0-9]{1,3}$'){throw 'TEST public IP not found.'}
$dir=Join-Path $root '.ssh'
New-Item -ItemType Directory -Path $dir -Force | Out-Null
$config=Join-Path $dir 'config'
$known=(Join-Path $dir 'known_hosts').Replace('\','/')
$key=$key.Replace('\','/')
$content=@"
Host soc-test
    HostName $ip
    User azureuser
    IdentityFile "$key"
    IdentitiesOnly yes
    PasswordAuthentication no
    ForwardAgent no
    HostKeyAlgorithms ssh-ed25519
    StrictHostKeyChecking ask
    UserKnownHostsFile "$known"
    ConnectTimeout 15
Host soc-app
    HostName 10.42.10.4
    User azureuser
    IdentityFile "$key"
    ProxyJump soc-test
    IdentitiesOnly yes
    PasswordAuthentication no
    ForwardAgent no
    HostKeyAlgorithms ssh-ed25519
    StrictHostKeyChecking ask
    UserKnownHostsFile "$known"
    ConnectTimeout 15
"@
[IO.File]::WriteAllText($config,($content -replace "`r`n","`n"),[Text.UTF8Encoding]::new($false))
Write-Host 'Created ignored .ssh/config for soc-test and soc-app (destination IP not printed).'
Write-Host 'Verify server key fingerprints through Azure Run Command before accepting SSH prompts.'
Write-Host 'Use: ssh -F .ssh/config soc-test; ssh -F .ssh/config soc-app (separately)'
