# Linux host logs, using the system-assigned VM identity and a single workspace.
# Included only when both compute and monitoring are enabled.
locals {
  syslog_enabled = var.enable_compute && local.monitoring_requested
}

resource "azurerm_monitor_data_collection_rule" "linux" {
  count               = local.syslog_enabled ? 1 : 0
  name                = "dcr-linux-${var.project_name}"
  resource_group_name = azurerm_resource_group.lab.name
  location            = azurerm_resource_group.lab.location
  kind                = "Linux"
  description         = "Security-relevant Linux Syslog from the two lab VMs"
  tags                = local.tags

  destinations {
    log_analytics {
      name                  = "soc-workspace"
      workspace_resource_id = azurerm_log_analytics_workspace.soc[0].id
    }
  }

  data_flow {
    streams      = ["Microsoft-Syslog"]
    destinations = ["soc-workspace"]
  }

  data_sources {
    syslog {
      name           = "linux-auth-and-lab"
      streams        = ["Microsoft-Syslog"]
      facility_names = ["auth", "authpriv", "daemon", "user", "local0", "local1", "local2"]
      log_levels     = ["Info", "Notice", "Warning", "Error", "Critical", "Alert", "Emergency"]
    }
  }
}

resource "azurerm_virtual_machine_extension" "ama" {
  for_each                   = local.syslog_enabled ? toset(["app", "test"]) : toset([])
  name                       = "AzureMonitorLinuxAgent"
  virtual_machine_id         = azurerm_linux_virtual_machine.vm[each.key].id
  publisher                  = "Microsoft.Azure.Monitor"
  type                       = "AzureMonitorLinuxAgent"
  type_handler_version       = "1.0"
  auto_upgrade_minor_version = true
  automatic_upgrade_enabled  = true
  tags                       = local.tags
}

resource "azurerm_monitor_data_collection_rule_association" "linux" {
  for_each                = local.syslog_enabled ? toset(["app", "test"]) : toset([])
  name                    = "dcra-linux-${each.key}"
  target_resource_id      = azurerm_linux_virtual_machine.vm[each.key].id
  data_collection_rule_id = azurerm_monitor_data_collection_rule.linux[0].id
  depends_on              = [azurerm_virtual_machine_extension.ama]
}
