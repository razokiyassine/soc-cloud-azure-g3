param(
  [Parameter(Mandatory)][ValidatePattern('^[a-z0-9]+$')][string]$Region,
  [Parameter(Mandatory)][ValidatePattern('^Standard_[A-Za-z0-9_]+$')][string]$AppSku,
  [Parameter(Mandatory)][ValidatePattern('^Standard_[A-Za-z0-9_]+$')][string]$TestSku,
  [ValidateRange(1,720)][int]$Hours = 12
)
$ErrorActionPreference = 'Stop'
# Public price catalogue; no authentication, resource creation, or billing changes.
function Get-RetailRows([string]$Filter) {
  $url = 'https://prices.azure.com/api/retail/prices?api-version=2023-01-01-preview&currencyCode=USD&$filter=' + [Uri]::EscapeDataString($Filter)
  do {
    $page = Invoke-RestMethod -Uri $url -TimeoutSec 45
    foreach ($item in $page.Items) { $item }
    $url = $page.NextPageLink
  } while ($url)
}
Write-Host "Price catalogue: $Region / USD / $Hours hours, non-Spot Linux VM compute only"
$result = foreach ($spec in @(@{Role='APP';Sku=$AppSku},@{Role='TEST';Sku=$TestSku})) {
  $filter = "armRegionName eq '$Region' and armSkuName eq '$($spec.Sku)' and serviceName eq 'Virtual Machines' and priceType eq 'Consumption'"
  $rows = @(Get-RetailRows $filter | Where-Object { $_.unitOfMeasure -eq '1 Hour' -and $_.productName -notmatch 'Windows|SQL|Red Hat|SUSE' -and $_.skuName -notmatch 'Spot|Low Priority' -and $_.meterName -notmatch 'Spot|Low Priority' -and $_.retailPrice -gt 0 })
  if ($rows.Count -eq 0) { Write-Warning "No matching Linux list price for $($spec.Role) $($spec.Sku)"; continue }
  # If the catalogue exposes multiple distinct candidates, show them all; do not guess.
  foreach ($row in $rows | Sort-Object productName,skuName,retailPrice -Unique) {
    [PSCustomObject]@{Role=$spec.Role;SKU=$spec.Sku;Product=$row.productName;Meter=$row.meterName;USDperHour=$row.retailPrice;USDforHours=[Math]::Round($row.retailPrice*$Hours,4)}
  }
}
$result | Format-Table -AutoSize -Wrap
Write-Host 'Compute prices only. Disks, IPs, connectivity, monitoring, storage, and workflow costs are excluded. Check the Azure Pricing Calculator before approval.'
