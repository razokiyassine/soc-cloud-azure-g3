# Dedicated network telemetry sink, independent of V1 data.
# Flow log resource is deployed separately using ARM because the installed
# azurerm_network_watcher_flow_log schema has no managed identity block.
variable "enable_v2_flow_storage" {
  description = "Create the approved dedicated VNet Flow Logs storage and writer identity."
  type        = bool
  default     = false
}

resource "azurerm_storage_account" "flow_v2" {
  count                           = var.enable_v2_flow_storage ? 1 : 0
  name                            = "stflowg3v2${substr(sha256(data.azurerm_client_config.current.subscription_id), 0, 8)}"
  resource_group_name             = azurerm_resource_group.lab.name
  location                        = azurerm_resource_group.lab.location
  account_tier                    = "Standard"
  account_replication_type        = "LRS"
  account_kind                    = "StorageV2"
  access_tier                     = "Hot"
  min_tls_version                 = "TLS1_2"
  https_traffic_only_enabled      = true
  allow_nested_items_to_be_public = false
  shared_access_key_enabled       = false
  public_network_access           = "Enabled"
  tags                            = merge(local.tags, { purpose = "vnet-flow-logs-v2" })

  # Explicit trusted-service exception on this new account only.
  # Data-plane access additionally requires RBAC; no VM subnet or public IP allowlist.
  network_rules {
    default_action = "Deny"
    bypass         = ["AzureServices"]
  }
}

resource "azurerm_user_assigned_identity" "flow_v2" {
  count               = var.enable_v2_flow_storage ? 1 : 0
  name                = "id-soc-cloud-g3-flow-v2"
  resource_group_name = azurerm_resource_group.lab.name
  location            = azurerm_resource_group.lab.location
  tags                = local.tags
}

resource "azurerm_role_assignment" "flow_v2" {
  count                            = var.enable_v2_flow_storage ? 1 : 0
  scope                            = azurerm_storage_account.flow_v2[0].id
  role_definition_name             = "Storage Blob Data Contributor"
  principal_id                     = azurerm_user_assigned_identity.flow_v2[0].principal_id
  principal_type                   = "ServicePrincipal"
  skip_service_principal_aad_check = true
}
