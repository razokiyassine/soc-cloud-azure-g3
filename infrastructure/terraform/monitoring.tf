# These services are opt-in until the subscription, region, costs and permissions are approved.
locals {
  monitoring_requested = var.enable_monitoring || var.enable_sentinel || var.enable_activity_log_export
}

data "azurerm_client_config" "current" {}

resource "azurerm_log_analytics_workspace" "soc" {
  count                        = local.monitoring_requested ? 1 : 0
  name                         = "law-${var.project_name}-${substr(sha256(data.azurerm_client_config.current.subscription_id), 0, 8)}"
  location                     = azurerm_resource_group.lab.location
  resource_group_name          = azurerm_resource_group.lab.name
  sku                          = "PerGB2018"
  retention_in_days            = 30
  daily_quota_gb               = var.daily_log_cap_gb
  local_authentication_enabled = false
  tags                         = local.tags
}

resource "azurerm_sentinel_log_analytics_workspace_onboarding" "soc" {
  count        = var.enable_sentinel ? 1 : 0
  workspace_id = azurerm_log_analytics_workspace.soc[0].id
}

# An Activity Log diagnostic setting exports subscription-level logs, not just a single RG.
# Enable only after the owner confirms this subscription is dedicated/authorized for the lab.
resource "azurerm_monitor_diagnostic_setting" "activity" {
  count                      = var.enable_activity_log_export ? 1 : 0
  name                       = "diag-activity-${var.project_name}"
  target_resource_id         = "/subscriptions/${data.azurerm_client_config.current.subscription_id}"
  log_analytics_workspace_id = azurerm_log_analytics_workspace.soc[0].id

  dynamic "enabled_log" {
    for_each = toset(["Administrative", "Security", "Policy", "Alert", "ResourceHealth"])
    content {
      category = enabled_log.value
    }
  }
}
