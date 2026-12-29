# Read-only AMA and event-channel health on the dedicated Windows endpoint.
$ErrorActionPreference='Stop'
if($env:COMPUTERNAME -ine 'soc-win'){throw 'Wrong host.'}
Write-Host '--- AMA services and processes ---'
$svc=@(Get-Service | Where-Object {$_.Name -match 'AzureMonitor|MonAgent|AMACore|HealthService' -or $_.DisplayName -match 'Azure Monitor|Monitoring Agent'})
if($svc.Count){$svc|Select-Object Name,Status|Format-Table -AutoSize|Out-String|Write-Host}else{Write-Host 'No matching service name; process check follows.'}
$proc=@(Get-Process | Where-Object {$_.ProcessName -match 'MonAgent|AzureMonitor|AMACore|HealthService|MetricsExtension'})
if($proc.Count){$proc|Select-Object ProcessName -Unique|Format-Table -AutoSize|Out-String|Write-Host}
Write-Host "MonAgentCore running: $([bool]($proc.ProcessName -contains 'MonAgentCore'))"
Write-Host '--- AMA configuration cache ---'
$stores=@(Get-ChildItem 'C:\WindowsAzure\Resources' -Directory -Filter 'AMADataStore.*' -ErrorAction SilentlyContinue)
Write-Host "AMA data stores: $($stores.Count)"
foreach($store in $stores){
  $chunks=Join-Path $store.FullName 'mcs\configchunks'
  $files=@(Get-ChildItem -LiteralPath $chunks -File -ErrorAction SilentlyContinue|Where-Object {$_.Length -le 5MB})
  $sec=0;$sys=0
  foreach($file in $files){
    if(Select-String -LiteralPath $file.FullName -SimpleMatch '4625' -Quiet -ErrorAction SilentlyContinue){$sec++}
    if(Select-String -LiteralPath $file.FullName -SimpleMatch 'Sysmon' -Quiet -ErrorAction SilentlyContinue){$sys++}
  }
  Write-Host "Readable config chunks (<=5MiB): $($files.Count); 4625 marker: $sec; Sysmon marker: $sys"
  if($files.Count){Write-Host "Latest config UTC: $(($files|Sort-Object LastWriteTimeUtc -Descending|Select-Object -First 1).LastWriteTimeUtc.ToString('o'))"}
}
Write-Host '--- Local channels ---'
foreach($channel in @('Security','Microsoft-Windows-Sysmon/Operational')){
  $log=Get-WinEvent -ListLog $channel -ErrorAction SilentlyContinue
  if($log){Write-Host "$channel | enabled=$($log.IsEnabled) | records=$($log.RecordCount)"}else{Write-Host "$channel | unavailable"}
}
$os=Get-CimInstance Win32_OperatingSystem
Write-Host "Free RAM MiB: $([math]::Round($os.FreePhysicalMemory/1024))"
Write-Host 'Read-only check. No restart, install or configuration change.'
