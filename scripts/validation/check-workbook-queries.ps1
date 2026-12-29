# Execute the actual seven dashboard queries in the existing lab workspace.
$ErrorActionPreference='Stop'
$root=Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
$queries=[IO.File]::ReadAllText((Join-Path $root 'dashboard/queries.json'))|ConvertFrom-Json
$workspace=(& az monitor log-analytics workspace list -g rg-soc-cloud-g3 --query '[0].customerId' -o tsv)
if($LASTEXITCODE -ne 0 -or $workspace -notmatch '^[a-f0-9-]{36}$'){throw 'Workspace unavailable.'}
$token=& az account get-access-token --resource 'https://api.loganalytics.io' --query accessToken -o tsv
if($LASTEXITCODE -ne 0 -or -not $token){throw 'Query token unavailable.'}
$headers=@{Authorization="Bearer $token"}
try{
  $results=@(foreach($item in $queries){
    try{
      $body=@{query=[string]$item.query;timespan='PT24H'}|ConvertTo-Json -Compress
      $response=Invoke-RestMethod -Uri "https://api.loganalytics.azure.com/v1/workspaces/$workspace/query" -Method Post -Headers $headers -ContentType 'application/json' -Body $body -TimeoutSec 45
      $count=0;foreach($table in $response.tables){$count+=$table.rows.Count}
      [pscustomobject]@{Panel=$item.id;Query='OK';Rows=$count;Detail=$item.title}
    }catch{[pscustomobject]@{Panel=$item.id;Query='FAIL';Rows='-';Detail=($_.ErrorDetails.Message -replace '[\r\n]+',' ')}}
  })
  $dir=Join-Path $root 'results/raw';New-Item -ItemType Directory -Path $dir -Force|Out-Null
  $results|Export-Csv -LiteralPath (Join-Path $dir 'workbook-preflight.csv') -NoTypeInformation -Encoding UTF8
  $results|Format-Table -Wrap -AutoSize
  Write-Host "Queries OK: $(@($results|Where-Object Query -eq 'OK').Count)/$($results.Count). No Azure resources created."
}finally{Remove-Variable token,headers -ErrorAction SilentlyContinue}
