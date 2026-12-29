# Offline regression test: deliberately mock Azure CLI responses, including multiple JSON rows.
$ErrorActionPreference = 'Stop'
function global:az {
    $global:LASTEXITCODE = 0
    $key = "$($args[0]) $($args[1])"
    switch ($key) {
        'account show' { '{"name":"Azure for Students","state":"Enabled","id":"mock"}' }
        'provider show' { '"Registered"' }
        'policy assignment' { '[{"name":"Allowed resource deployment regions","parameters":{"listOfAllowedLocations":{"value":["francecentral","spaincentral"]}},"enforcementMode":"Default"},{"name":"Other policy","parameters":{}}]' }
        'vm list-skus' {
            if ($args -contains 'francecentral') {
                '[{"sku":"Standard_B2ms","family":"standardBSFamily","capabilities":[{"name":"vCPUs","value":"2"},{"name":"MemoryGB","value":"8"},{"name":"CpuArchitectureType","value":"x64"}],"restrictions":[]},{"sku":"Standard_B2s","family":"standardBSFamily","capabilities":[{"name":"vCPUs","value":"2"},{"name":"MemoryGB","value":"4"}],"restrictions":[]},{"sku":"Standard_D2s_v5","family":"standardDSv5Family","capabilities":[{"name":"vCPUs","value":"2"},{"name":"MemoryGB","value":"8"}],"restrictions":[{"reasonCode":"NotAvailableForSubscription"}]}]'
            } else { '[]' }
        }
        'vm list-usage' { '[{"name":"cores","current":0,"limit":10},{"name":"standardBSFamily","current":0,"limit":4}]' }
        default { throw "Unexpected mock command: $args" }
    }
}
try {
    $probe = Join-Path (Split-Path $PSScriptRoot -Parent) 'setup\find-azure-region.ps1'
    $output = (& $probe 6>&1 | Out-String)
    $output
    foreach ($expected in @('francecentral: totalSKUs=3; matching=3; restricted=1; unrestricted=2','spaincentral: totalSKUs=0; matching=0; restricted=0; unrestricted=0','Standard_B2ms','Standard_B2s','OK','Regional=10/4 needed')) {
        if (-not $output.Contains($expected)) { throw "Expected output not found: $expected" }
    }
    Write-Host 'PASS: multiple JSON rows, empty region, restriction and regional/family quotas.'
} finally { Remove-Item Function:\az -ErrorAction SilentlyContinue }
