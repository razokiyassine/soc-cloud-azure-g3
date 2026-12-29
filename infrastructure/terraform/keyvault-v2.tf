# Opt-in isolated secret-management experiment on TEST only, not the K3s node.
variable "enable_v2_keyvault" {
  description = "Enable the approved Key Vault V2 lab and its dedicated test identities."
  type        = bool
  default     = false
}

locals {
  keyvault_v2_enabled = var.enable_v2_keyvault && var.enable_compute && local.monitoring_requested
  kv_v2_identities    = local.keyvault_v2_enabled ? toset(["operator", "reader"]) : toset([])
}

resource "azurerm_user_assigned_identity" "kv_v2" {
  for_each            = local.kv_v2_identities
  name                = "id-${var.project_name}-kv-${each.key}"
  resource_group_name = azurerm_resource_group.lab.name
  location            = azurerm_resource_group.lab.location
  tags                = local.tags
}

resource "azurerm_key_vault" "v2" {
  count                         = local.keyvault_v2_enabled ? 1 : 0
  name                          = "kv-socg3-v2-${substr(sha256(data.azurerm_client_config.current.subscription_id), 0, 8)}"
  resource_group_name           = azurerm_resource_group.lab.name
  location                      = azurerm_resource_group.lab.location
  tenant_id                     = data.azurerm_client_config.current.tenant_id
  sku_name                      = "standard"
  rbac_authorization_enabled    = true
  public_network_access_enabled = true # public DNS endpoint, firewall default deny; not Private Link
  soft_delete_retention_days    = 7
  purge_protection_enabled      = true # irreversible for this vault until retention expires; approval required
  tags                          = local.tags

  network_acls {
    bypass                     = "None"
    default_action             = "Deny"
    virtual_network_subnet_ids = [azurerm_subnet.test.id]
  }
}

resource "azurerm_role_assignment" "kv_v2" {
  for_each                         = local.kv_v2_identities
  scope                            = azurerm_key_vault.v2[0].id
  role_definition_name             = each.key == "operator" ? "Key Vault Secrets Officer" : "Key Vault Secrets User"
  principal_id                     = azurerm_user_assigned_identity.kv_v2[each.key].principal_id
  principal_type                   = "ServicePrincipal"
  skip_service_principal_aad_check = true
}

resource "azurerm_monitor_diagnostic_setting" "kv_v2" {
  count                      = local.keyvault_v2_enabled ? 1 : 0
  name                       = "diag-kv-${var.project_name}-v2"
  target_resource_id         = azurerm_key_vault.v2[0].id
  log_analytics_workspace_id = azurerm_log_analytics_workspace.soc[0].id
  enabled_log {
    category = "AuditEvent"
  }
  # No secret content passed into Terraform or stored as a terraform resource.
}
