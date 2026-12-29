locals {
  storage_account_name = "st${substr(replace(var.project_name, "-", ""), 0, 13)}${substr(sha256(data.azurerm_client_config.current.subscription_id), 0, 8)}"
}

resource "azurerm_storage_account" "lab" {
  count                           = var.enable_storage ? 1 : 0
  name                            = local.storage_account_name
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
  tags                            = local.tags

  # Public DNS endpoint, but access denied except from lab service-endpoint subnets.
  # This is not a Private Endpoint. Data access additionally requires Entra/RBAC.
  network_rules {
    default_action             = "Deny"
    bypass                     = ["None"]
    virtual_network_subnet_ids = [azurerm_subnet.app.id, azurerm_subnet.test.id]
  }

  blob_properties {
    versioning_enabled = true
    delete_retention_policy {
      days = 7
    }
    container_delete_retention_policy {
      days = 7
    }
  }
}

resource "azurerm_storage_container" "lab" {
  for_each              = var.enable_storage ? toset(["lab-data", "lab-reports"]) : toset([])
  name                  = each.key
  storage_account_id    = azurerm_storage_account.lab[0].id
  container_access_type = "private"
}

resource "azurerm_monitor_diagnostic_setting" "blob" {
  count                          = var.enable_storage && local.monitoring_requested ? 1 : 0
  name                           = "diag-blob-${var.project_name}"
  target_resource_id             = "${azurerm_storage_account.lab[0].id}/blobServices/default"
  log_analytics_workspace_id     = azurerm_log_analytics_workspace.soc[0].id
  log_analytics_destination_type = "Dedicated"

  dynamic "enabled_log" {
    for_each = toset(["StorageRead", "StorageWrite", "StorageDelete"])
    content {
      category = enabled_log.value
    }
  }
}
