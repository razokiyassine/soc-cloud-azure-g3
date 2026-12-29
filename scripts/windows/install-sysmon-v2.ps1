# Azure Run Command on the dedicated lab endpoint only. No external target or remote login.
$ErrorActionPreference='Stop'
if($env:COMPUTERNAME -ine 'soc-win'){throw 'Wrong host.'}
$dir=Join-Path $env:ProgramData 'SocG3-WinV2'
$marker=Join-Path $dir 'installed-by-lab.txt'
$existing=@(Get-Service -Name Sysmon,Sysmon64 -ErrorAction SilentlyContinue)
if($existing.Count -and -not (Test-Path -LiteralPath $marker)){throw 'Existing Sysmon installation not owned by the lab. No overwrite.'}
if(-not (Test-Path -LiteralPath $dir)){New-Item -ItemType Directory -Path $dir|Out-Null}
$config=Join-Path $dir 'sysmon-v2.xml'
if(-not $existing.Count){
  $zip=Join-Path $dir 'Sysmon.zip'
  $stage=Join-Path $dir ('download-'+[guid]::NewGuid().ToString('N'))
  [Net.ServicePointManager]::SecurityProtocol=[Net.SecurityProtocolType]::Tls12
  Invoke-WebRequest -UseBasicParsing -Uri 'https://download.sysinternals.com/files/Sysmon.zip' -OutFile $zip -TimeoutSec 120
  Expand-Archive -LiteralPath $zip -DestinationPath $stage
  $exe=Join-Path $stage 'Sysmon64.exe'
  $sig=Get-AuthenticodeSignature -LiteralPath $exe
  if($sig.Status -ne 'Valid' -or $sig.SignerCertificate.Subject -notmatch 'Microsoft Corporation'){throw 'Microsoft Sysmon signature not verified.'}
  # Only the synthetic probe command is collected; no general process command-line harvesting.
  $xml=@'
<Sysmon schemaversion="4.50">
  <HashAlgorithms>SHA256</HashAlgorithms>
  <EventFiltering>
    <RuleGroup name="SOC G3 synthetic process only" groupRelation="and">
      <ProcessCreate onmatch="include">
        <Image condition="end with">\cmd.exe</Image>
        <CommandLine condition="contains">SOCG3-WIN-V2-PROBE-</CommandLine>
      </ProcessCreate>
    </RuleGroup>
  </EventFiltering>
</Sysmon>
'@
  [IO.File]::WriteAllText($config,$xml,[Text.UTF8Encoding]::new($false))
  & $exe -accepteula -i $config
  if($LASTEXITCODE -ne 0){throw 'Sysmon install failed; inspect service before retry.'}
  [IO.File]::WriteAllText($marker,'SOC G3 V2')
  Write-Host 'Microsoft signature: PASS; synthetic process filter installed.'
}else{Write-Host 'Existing lab-owned Sysmon installation retained.'}
& auditpol.exe /set '/subcategory:Logon' /failure:enable
if($LASTEXITCODE -ne 0){throw 'Failed to enable Logon failure auditing.'}
$svc=@(Get-Service -Name Sysmon,Sysmon64 -ErrorAction SilentlyContinue|Where-Object Status -eq Running)
if($svc.Count -ne 1){throw 'Sysmon service not running.'}
Get-WinEvent -ListLog 'Microsoft-Windows-Sysmon/Operational'|Select-Object LogName,IsEnabled,RecordCount|Format-Table -AutoSize
if(-not @(Get-Service -ErrorAction SilentlyContinue|Where-Object {$_.Name -match '^AzureMonitorAgent$|^AzureMonitorAgentLauncher$'}|Where-Object Status -eq Running).Count){Write-Warning 'AMA service name/status not confirmed locally; check extension in Azure.'}
Write-Host 'SYSMON_V2_INSTALL=PASS | central ingestion still pending.'
