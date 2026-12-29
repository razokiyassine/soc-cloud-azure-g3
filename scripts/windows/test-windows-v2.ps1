# Benign test: one local process and three local logon failures for a nonexistent lab account.
$ErrorActionPreference='Stop'
if($env:COMPUTERNAME -ine 'soc-win'){throw 'Wrong host.'}
if(-not (Test-Path -LiteralPath (Join-Path $env:ProgramData 'SocG3-WinV2/installed-by-lab.txt'))){throw 'Lab Sysmon not installed.'}
$start=Get-Date
$run=[guid]::NewGuid().ToString('N').Substring(0,10)
$user="socg3fail-$run"
if(Get-LocalUser -Name $user -ErrorAction SilentlyContinue){throw 'Test account unexpectedly exists.'}
$src=@'
using System;
using System.Runtime.InteropServices;
public static class SocG3LogonProbe {
  [DllImport("advapi32.dll", SetLastError=true, CharSet=CharSet.Unicode)]
  public static extern bool LogonUser(string name,string domain,string pass,int kind,int provider,out IntPtr token);
  [DllImport("kernel32.dll", SetLastError=true)] public static extern bool CloseHandle(IntPtr token);
}
'@
Add-Type -TypeDefinition $src
for($i=0;$i -lt 3;$i++){
  $handle=[IntPtr]::Zero
  if([SocG3LogonProbe]::LogonUser($user,'.','Synthetic-NeverARealCredential!',2,0,[ref]$handle)){
    [void][SocG3LogonProbe]::CloseHandle($handle);throw 'Unexpected successful logon.'
  }
  Start-Sleep -Milliseconds 300
}
& cmd.exe /d /c "echo SOCG3-WIN-V2-PROBE-$run"|Out-Null
$logon=@();$proc=@()
for($attempt=0;$attempt -lt 10;$attempt++){
  $logon=@(Get-WinEvent -FilterHashtable @{LogName='Security';Id=4625;StartTime=$start} -ErrorAction SilentlyContinue|Where-Object {$_.ToXml() -match [regex]::Escape($user)})
  $proc=@(Get-WinEvent -FilterHashtable @{LogName='Microsoft-Windows-Sysmon/Operational';Id=1;StartTime=$start} -ErrorAction SilentlyContinue|Where-Object {$_.ToXml() -match [regex]::Escape("SOCG3-WIN-V2-PROBE-$run")})
  if($logon.Count -ge 3 -and $proc.Count -ge 1){break}
  Start-Sleep -Seconds 2
}
Write-Host "Run ID: $run"
Write-Host "Local matching 4625 logon failures: $($logon.Count) (expected >=3)"
Write-Host "Local matching Sysmon process events: $($proc.Count) (expected >=1)"
if($logon.Count -lt 3 -or $proc.Count -lt 1){throw 'Local event evidence incomplete.'}
Write-Host 'WINDOWS_V2_LOCAL_TEST=PASS | no user created, no real credential used; central ingestion pending.'
