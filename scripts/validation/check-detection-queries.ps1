param([string[]]$Ids=@())
# Execute real catalog KQL queries against the existing lab workspace. No rule creation.
$ErrorActionPreference='Stop'
$root=Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
$catalog=(Get-Content -LiteralPath (Join-Path $root 'detections/catalog.json') -Raw | ConvertFrom-Json).rules
$workspace=(& az monitor log-analytics workspace list -g rg-soc-cloud-g3 --query '[0].customerId' -o tsv)
if($LASTEXITCODE -ne 0 -or $workspace -notmatch '^[a-f0-9-]{36}$'){throw 'Lab workspace ID unavailable.'}
$token=& az account get-access-token --resource 'https://api.loganalytics.io' --query accessToken -o tsv
if($LASTEXITCODE -ne 0 -or -not $token){throw 'Cannot obtain query token.'}
$headers=@{Authorization="Bearer $token"}
try {
  $results=@(foreach($rule in $catalog){
    if($Ids.Count -gt 0 -and $rule.id -notin $Ids){continue}
    # Windows PowerShell 5.1 attaches extended file-provider properties to
    # Get-Content -Raw strings. ReadAllText returns a plain System.String.
    $query=[IO.File]::ReadAllText((Join-Path $root ('detections/'+$rule.query_file)),[Text.Encoding]::UTF8)
    try {
      $body=@{query=$query;timespan=$(if($rule.id -eq 'R27'){'P2D'}else{'PT15M'})}|ConvertTo-Json -Compress
      if((ConvertFrom-Json $body).query -isnot [string]){throw 'Local payload validation failed: query is not a JSON string.'}
      $response=Invoke-RestMethod -Uri "https://api.loganalytics.azure.com/v1/workspaces/$workspace/query" -Headers $headers -Method Post -ContentType 'application/json' -Body $body -TimeoutSec 35
      $count=0;foreach($table in $response.tables){$count+=$table.rows.Count}
      [pscustomobject]@{Rule=$rule.id;Source=$rule.source;Query='OK';Hits=$count;Detail='Executed; not yet a positive/negative validation'}
    }catch{
      $detail=($_.ErrorDetails.Message -replace '[\r\n]+',' ')
      if(-not $detail){$detail=$_.Exception.Message}
      if($detail.Length -gt 300){$detail=$detail.Substring(0,300)}
      [pscustomobject]@{Rule=$rule.id;Source=$rule.source;Query='FAIL';Hits='-';Detail=$detail}
    }
  })
  $results|Format-Table -Wrap -AutoSize
  $dir=Join-Path $root 'results/raw';New-Item -ItemType Directory -Path $dir -Force|Out-Null
  $results|Export-Csv -LiteralPath (Join-Path $dir 'kql-preflight.csv') -NoTypeInformation -Encoding UTF8
  Write-Host "Queries OK: $(@($results|Where-Object Query -eq 'OK').Count)/$($results.Count). No rules installed."
} finally {Remove-Variable token,headers -ErrorAction SilentlyContinue}
