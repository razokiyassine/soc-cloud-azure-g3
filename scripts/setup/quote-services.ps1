param([ValidatePattern('^[a-z0-9]+$')][string]$Region = 'italynorth')
$ErrorActionPreference = 'Stop'
function Get-RetailRows([string]$Filter) {
    $url = 'https://prices.azure.com/api/retail/prices?api-version=2023-01-01-preview&currencyCode=USD&$filter=' + [Uri]::EscapeDataString($Filter)
    do {
        $page = Invoke-RestMethod -Uri $url -TimeoutSec 45
        foreach ($item in $page.Items) { $item }
        $url = $page.NextPageLink
    } while ($url)
}
function Show-Prices([string]$Title,[string]$Filter,[scriptblock]$Match) {
    Write-Host "`n--- $Title ---"
    try {
        $rows = @(Get-RetailRows "armRegionName eq '$Region' and priceType eq 'Consumption' and $Filter" | Where-Object $Match | Sort-Object productName,meterName,unitOfMeasure,retailPrice,tierMinimumUnits -Unique)
        if ($rows.Count -eq 0) { Write-Warning 'No matching meters; verify with the Azure Pricing Calculator.'; return }
        $rows | Select-Object productName,meterName,unitOfMeasure,retailPrice,tierMinimumUnits | Format-Table -AutoSize -Wrap
    } catch { Write-Warning ('Catalogue query failed: ' + $_.Exception.Message) }
}
Write-Host "Regional retail list prices: $Region (USD, not a bill)."
Show-Prices 'OS SSD LRS E4 32GiB and E6 64GiB' "serviceName eq 'Storage' and contains(productName, 'Standard SSD Managed Disks')" { $_.productName -notmatch 'ZRS' -and $_.meterName -match '(^|\s)E[46](\s|$)|Transaction' -and $_.meterName -notmatch 'ZRS' }
Show-Prices 'Standard public static IPv4 (two planned)' "serviceName eq 'Virtual Network'" { ($_.productName + ' ' + $_.meterName) -match 'IP Address|Public IP|IPv4' -and ($_.productName + ' ' + $_.meterName) -match 'Standard|Static' -and $_.meterName -notmatch 'IPv6|Basic' }
Show-Prices 'Log Analytics pay-as-you-go ingestion' "serviceName eq 'Log Analytics'" { ($_.productName + ' ' + $_.meterName) -match 'Data Ingestion|Pay.As.You.Go' -and $_.meterName -notmatch 'Basic|Auxiliary|Commitment|Dedicated|Archive' }
Show-Prices 'Microsoft Sentinel pay-as-you-go' "serviceName eq 'Sentinel'" { ($_.productName + ' ' + $_.meterName) -match 'Analysis|Pay.As.You.Go|Analytics Logs' -and $_.meterName -notmatch 'Commitment|100 GB|200 GB|300 GB|400 GB|500 GB|Data Lake|Basic|Auxiliary' }
Show-Prices 'Blob Hot LRS storage/data operations' "serviceName eq 'Storage' and contains(productName, 'Blob Storage')" { ($_.productName + ' ' + $_.meterName) -match 'Hot' -and ($_.productName + ' ' + $_.meterName) -match 'LRS' -and $_.meterName -match 'Data Stored|Read Operations|Write Operations' }
Write-Host 'These are meter candidates, not a complete quote. Free trial, region eligibility, taxes, traffic, transaction quantities, and retention need separate verification.'
