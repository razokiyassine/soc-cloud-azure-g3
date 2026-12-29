# Read-only J1 inventory, Windows PowerShell 5.1. No account creation or role assignment.
$ErrorActionPreference = 'Stop'
$root = (Resolve-Path (Join-Path $PSScriptRoot '../..')).Path
$state = Get-Content -LiteralPath (Join-Path $root 'infrastructure/terraform/terraform.tfstate') -Raw -Encoding UTF8 | ConvertFrom-Json
$rg = 'rg-soc-cloud-g3'
function Get-StateInstance([string]$Type, [string]$Name) {
    $matches = @($state.resources | Where-Object {$_.type -eq $Type -and $_.mode -eq 'managed'} | ForEach-Object {$_.instances} | Where-Object {$_.attributes.name -eq $Name})
    if ($matches.Count -ne 1) {throw "Missing or ambiguous lab state resource: $Type / $Name"}
    $matches[0].attributes
}
$rgState = Get-StateInstance 'azurerm_resource_group' $rg
$subscriptionId = ([string]$rgState.id -split '/')[2]
$accountJson = & az account show --query '{id:id,name:name,state:state}' -o json --only-show-errors
if ($LASTEXITCODE -ne 0) {throw 'Azure login unavailable.'}
$account = ($accountJson -join "`n") | ConvertFrom-Json
if ($account.id -ne $subscriptionId -or $account.state -ne 'Enabled') {throw 'Wrong or disabled subscription. Stop.'}
Write-Host "Subscription verified: $($account.name) ($($account.state))"

# Only our own Graph identity; never enumerate EMSI users or groups.
Write-Host "`n--- Signed-in identity (no name, email or ID) ---"
$ids = @{}
$meJson = & az rest --method get --url 'https://graph.microsoft.com/v1.0/me?$select=id,userType' -o json --only-show-errors
if ($LASTEXITCODE -eq 0) {
    $me = ($meJson -join "`n") | ConvertFrom-Json
    if ($me.id) {$ids[[string]$me.id] = 'Current operator'}
    $userType = if ($me.userType) {$me.userType} else {'Not returned'}
    Write-Host "Own identity ID available: $([bool]$me.id) | Account type: $userType"
} else {Write-Warning 'Graph own-user query unavailable. Continue with lab managed identities; check own Azure access in portal.'}
Write-Host 'Directory administration not tested again: Entra portal returned insufficient privileges. No directory changes attempted.'

Write-Host "`n--- Managed identities (live Azure, no principal IDs printed) ---"
$identityOk = $true
foreach ($spec in @(
    @{Type='azurerm_linux_virtual_machine';Name='vm-app-soc-cloud-g3';Label='APP VM';Api='2024-11-01'},
    @{Type='azurerm_linux_virtual_machine';Name='vm-test-soc-cloud-g3';Label='TEST VM';Api='2024-11-01'},
    @{Type='azurerm_logic_app_workflow';Name='la-soc-cloud-g3-notify';Label='SOAR notify';Api='2019-05-01'},
    @{Type='azurerm_logic_app_workflow';Name='la-soc-cloud-g3-ticket';Label='SOAR ticket';Api='2019-05-01'},
    @{Type='azurerm_logic_app_workflow';Name='la-soc-cloud-g3-containment';Label='SOAR containment';Api='2019-05-01'}
)) {
    $resource = Get-StateInstance $spec.Type $spec.Name
    $identityJson = & az resource show --ids $resource.id --api-version $spec.Api --query identity -o json --only-show-errors
    if ($LASTEXITCODE -ne 0) {$identityOk = $false; Write-Warning "Cannot inspect $($spec.Label) identity."; continue}
    $identity = ($identityJson -join "`n") | ConvertFrom-Json
    if ($identity.principalId) {
        $ids[[string]$identity.principalId] = $spec.Label
        $expectedPrincipal = @($resource.identity)[0].principal_id
        if (-not $expectedPrincipal -or $identity.principalId -ne $expectedPrincipal) {
            $identityOk = $false
            Write-Warning "$($spec.Label): live identity differs from Terraform state. Review before apply."
        } else {Write-Host "$($spec.Label): $($identity.type) enabled; matches state"}
    }
    else {$identityOk = $false; Write-Warning "$($spec.Label): no system-assigned identity returned."}
}

# Role assignments at the precise scopes, including inherited ones. Do not query
# or print unrelated tenant principals, and avoid --all with --scope.
$workspace = Get-StateInstance 'azurerm_log_analytics_workspace' 'law-soc-cloud-g3-00000000'
$data = Get-StateInstance 'azurerm_storage_container' 'lab-data'
$reports = Get-StateInstance 'azurerm_storage_container' 'lab-reports'
$nsg = Get-StateInstance 'azurerm_network_security_group' 'nsg-app-soc-cloud-g3'
$scopes = @(
    @{Label='Lab resource group';Id=$rgState.id},
    @{Label='Sentinel workspace';Id=$workspace.id},
    @{Label='Blob lab-data';Id=$data.id},
    @{Label='Blob lab-reports';Id=$reports.id},
    @{Label='APP NSG';Id=$nsg.id}
)
# --all without --scope lists assignments below subscription scope as well.
# Filter locally to applicable lab scopes; never display IDs or unrelated principal names.
$json = & az role assignment list --all --include-inherited --fill-principal-name false -o json --only-show-errors
if ($LASTEXITCODE -ne 0) {throw 'Subscription RBAC inventory failed; no ABAC plan should be applied.'}
# PS 5.1 emits a top-level JSON array as ONE pipeline object. Parentheses
# enumerate its elements before Where-Object; otherwise every scope looks empty.
$parsedRows = ($json -join "`n") | ConvertFrom-Json
$allRows = @($parsedRows | Where-Object {$_ -and $_.principalId})
Write-Host "`nParsed subscription role assignments: $($allRows.Count)"
function Get-ApplicableRows([string]$Target) {
    @($allRows | Where-Object {
        $assignmentScope = ([string]$_.scope).TrimEnd('/')
        $assignmentScope -eq $Target -or $Target.StartsWith(($assignmentScope + '/'),[StringComparison]::OrdinalIgnoreCase) -or $assignmentScope -match '^/providers/Microsoft\.Management/managementGroups/'
    })
}
# Verify the actual assignments expected from V1 state rather than trusting an empty listing.
$expected = @($state.resources | Where-Object {$_.type -eq 'azurerm_role_assignment' -and $_.mode -eq 'managed'} | ForEach-Object {$_.instances} | ForEach-Object {$_.attributes} | Where-Object {$_.id})
$missing = 0
Write-Host "`n--- Verification of existing Terraform role assignments ---"
foreach ($assignment in $expected) {
    $live = @($allRows | Where-Object {$_.id -eq $assignment.id})
    $label = if ($ids.ContainsKey([string]$assignment.principal_id)) {$ids[[string]$assignment.principal_id]} else {'State principal (not mapped)'}
    if ($live.Count -ne 1 -or -not $live[0].principalId -or -not $live[0].scope -or -not $live[0].roleDefinitionId) {
        # The default CLI listing has previously missed resource-level assignments.
        # Use the stable ARM API and exact V1 assignment resource ID, read-only.
        $singleJson = & az rest --method get --url ("https://management.azure.com" + $assignment.id + '?api-version=2022-04-01') -o json --only-show-errors
        if ($LASTEXITCODE -ne 0) {$missing++; Write-Warning "$label / $($assignment.role_definition_name): exact ARM GET failed."; continue}
        $single = ($singleJson -join "`n") | ConvertFrom-Json
        if ($single.id -ne $assignment.id -or -not $single.properties.principalId) {$missing++; Write-Warning "$label / $($assignment.role_definition_name): unexpected ARM response."; continue}
        $roleName = $assignment.role_definition_name
        if (([string]$single.properties.roleDefinitionId -split '/')[-1] -ne ([string]$assignment.role_definition_id -split '/')[-1]) {$roleName = 'Live role differs from state (review)'}
        $row = [pscustomobject]@{id=$single.id;principalId=$single.properties.principalId;roleDefinitionId=$single.properties.roleDefinitionId;roleDefinitionName=$roleName;scope=$single.properties.scope;condition=$single.properties.condition}
        $allRows = @($allRows | Where-Object {$_.id -ne $assignment.id}) + @($row)
        $live = @($row)
    }
    $principalOk = $live[0].principalId -eq $assignment.principal_id
    $scopeOk = $live[0].scope -eq $assignment.scope
    $roleOk = ([string]$live[0].roleDefinitionId -split '/')[-1] -eq ([string]$assignment.role_definition_id -split '/')[-1]
    $conditionOk = ([string]$live[0].condition).Trim() -eq ([string]$assignment.condition).Trim()
    if ($live.Count -ne 1 -or -not ($principalOk -and $scopeOk -and $roleOk -and $conditionOk)) {
        $missing++
        Write-Warning "$label / $($assignment.role_definition_name): principal=$principalOk scope=$scopeOk role=$roleOk condition=$conditionOk"
    } else {Write-Host "$label / $($assignment.role_definition_name): PASS"}
}
foreach ($scope in $scopes) {
    Write-Host "`n--- $($scope.Label): direct and inherited role assignments ---"
    $rows = @(Get-ApplicableRows $scope.Id)
    $known = @($rows | Where-Object {$ids.ContainsKey([string]$_.principalId)})
    if ($known.Count) {
        $known | ForEach-Object {
            [pscustomobject]@{Identity=$ids[[string]$_.principalId];Role=$_.roleDefinitionName;Scope=if($_.scope -eq $scope.Id){'Direct'}else{'Inherited/other'};Condition=if($_.condition){'Present'}else{'None'}}
        } | Format-Table -AutoSize
    } else {Write-Host 'No visible assignments for inspected lab identities at this scope.'}
    Write-Host "Other principal assignments (names hidden): $($rows.Count - $known.Count)"
}
Write-Host "`n--- Result ---"
Write-Host "All five identities fetched and match state: $identityOk"
Write-Host "Existing V1 assignments confirmed by live inventory: $($expected.Count - $missing)/$($expected.Count)"
Write-Host "Missing or mismatched V1 assignments requiring review: $missing"
Write-Host 'Only read operations performed. No Azure/Entra setting, user, permission or resource modified.'
Write-Host 'Direct operator assignments do not include roles received through a group/PIM; verify View my access in Azure portal.'
Write-Host 'Do not change EMSI tenant policies, MFA settings or create identities without explicit authorization.'
