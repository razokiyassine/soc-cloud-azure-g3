# Temporary, isolated endpoint; no inbound RDP/SSH and no new workspace.
variable "enable_v2_windows" {
  type    = bool
  default = false
}
variable "windows_v2_admin_password" {
  type      = string
  sensitive = true
  default   = null
}
variable "windows_v2_image_sku" {
  type    = string
  default = "2022-datacenter-g2"
}
variable "windows_v2_image_version" {
  type    = string
  default = ""
}
variable "windows_v2_disk_gb" {
  type    = number
  default = 128
}

locals {
  windows_v2_enabled = var.enable_v2_windows && local.monitoring_requested
}

resource "azurerm_subnet" "windows_v2" {
  count                           = local.windows_v2_enabled ? 1 : 0
  name                            = "snet-win-v2"
  resource_group_name             = azurerm_resource_group.lab.name
  virtual_network_name            = azurerm_virtual_network.lab.name
  address_prefixes                = ["10.42.30.0/24"]
  default_outbound_access_enabled = false
}

resource "azurerm_network_security_group" "windows_v2" {
  count               = local.windows_v2_enabled ? 1 : 0
  name                = "nsg-win-${var.project_name}-v2"
  resource_group_name = azurerm_resource_group.lab.name
  location            = azurerm_resource_group.lab.location
  tags                = local.tags
  security_rule {
    name                       = "Deny-all-inbound"
    priority                   = 100
    direction                  = "Inbound"
    access                     = "Deny"
    protocol                   = "*"
    source_port_range          = "*"
    destination_port_range     = "*"
    source_address_prefix      = "*"
    destination_address_prefix = "*"
  }
  security_rule {
    name                       = "Deny-initiated-lab-access"
    priority                   = 100
    direction                  = "Outbound"
    access                     = "Deny"
    protocol                   = "*"
    source_port_range          = "*"
    destination_port_range     = "*"
    source_address_prefix      = "*"
    destination_address_prefix = "10.42.0.0/16"
  }
}

resource "azurerm_subnet_network_security_group_association" "windows_v2" {
  count                     = local.windows_v2_enabled ? 1 : 0
  subnet_id                 = azurerm_subnet.windows_v2[0].id
  network_security_group_id = azurerm_network_security_group.windows_v2[0].id
}

# Explicit low-cost outbound path for AMA/updates, not an inbound access path.
resource "azurerm_public_ip" "windows_v2" {
  count               = local.windows_v2_enabled ? 1 : 0
  name                = "pip-win-${var.project_name}-v2"
  resource_group_name = azurerm_resource_group.lab.name
  location            = azurerm_resource_group.lab.location
  allocation_method   = "Static"
  sku                 = "Standard"
  tags                = local.tags
}

resource "azurerm_network_interface" "windows_v2" {
  count               = local.windows_v2_enabled ? 1 : 0
  name                = "nic-win-${var.project_name}-v2"
  resource_group_name = azurerm_resource_group.lab.name
  location            = azurerm_resource_group.lab.location
  tags                = local.tags
  ip_configuration {
    name                          = "primary"
    subnet_id                     = azurerm_subnet.windows_v2[0].id
    private_ip_address_allocation = "Static"
    private_ip_address            = "10.42.30.4"
    public_ip_address_id          = azurerm_public_ip.windows_v2[0].id
  }
  depends_on = [azurerm_subnet_network_security_group_association.windows_v2]
}

resource "azurerm_windows_virtual_machine" "windows_v2" {
  count                 = local.windows_v2_enabled ? 1 : 0
  name                  = "vm-win-${var.project_name}"
  computer_name         = "soc-win"
  resource_group_name   = azurerm_resource_group.lab.name
  location              = azurerm_resource_group.lab.location
  size                  = "Standard_B2ls_v2"
  admin_username        = "labwinadmin"
  admin_password        = var.windows_v2_admin_password
  network_interface_ids = [azurerm_network_interface.windows_v2[0].id]
  secure_boot_enabled   = true
  vtpm_enabled          = true
  tags                  = merge(local.tags, { role = "windows-temporary" })
  os_disk {
    caching              = "ReadWrite"
    storage_account_type = "StandardSSD_LRS"
    disk_size_gb         = var.windows_v2_disk_gb
  }
  source_image_reference {
    publisher = "MicrosoftWindowsServer"
    offer     = "WindowsServer"
    sku       = var.windows_v2_image_sku
    version   = var.windows_v2_image_version
  }
  identity {
    type = "SystemAssigned"
  }
  lifecycle {
    precondition {
      condition     = var.windows_v2_admin_password != null && var.windows_v2_image_version != "" && contains([64, 128], var.windows_v2_disk_gb)
      error_message = "Use the verified image and locally generated lab-only credential."
    }
  }
}

# Standard Event table, not the separate Sentinel SecurityEvent connector.
# Sysmon is installed separately after the VM/AMA health check.
resource "azurerm_monitor_data_collection_rule" "windows_v2" {
  count               = local.windows_v2_enabled ? 1 : 0
  name                = "dcr-win-${var.project_name}-v2"
  resource_group_name = azurerm_resource_group.lab.name
  location            = azurerm_resource_group.lab.location
  kind                = "Windows"
  description         = "Targeted Windows lab security and Sysmon events"
  tags                = local.tags
  destinations {
    log_analytics {
      name                  = "soc-workspace"
      workspace_resource_id = azurerm_log_analytics_workspace.soc[0].id
    }
  }
  data_flow {
    streams      = ["Microsoft-Event"]
    destinations = ["soc-workspace"]
  }
  data_sources {
    windows_event_log {
      name           = "lab-security-and-sysmon"
      streams        = ["Microsoft-Event"]
      x_path_queries = ["Security!*[System[(EventID=4625 or EventID=4720 or EventID=4726)]]", "Microsoft-Windows-Sysmon/Operational!*[System[(EventID=1)]]"]
    }
  }
}

resource "azurerm_virtual_machine_extension" "windows_v2" {
  count                      = local.windows_v2_enabled ? 1 : 0
  name                       = "AzureMonitorWindowsAgent"
  virtual_machine_id         = azurerm_windows_virtual_machine.windows_v2[0].id
  publisher                  = "Microsoft.Azure.Monitor"
  type                       = "AzureMonitorWindowsAgent"
  type_handler_version       = "1.0"
  auto_upgrade_minor_version = true
  automatic_upgrade_enabled  = true
  tags                       = local.tags
}

resource "azurerm_monitor_data_collection_rule_association" "windows_v2" {
  count                   = local.windows_v2_enabled ? 1 : 0
  name                    = "dcra-win-${var.project_name}-v2"
  target_resource_id      = azurerm_windows_virtual_machine.windows_v2[0].id
  data_collection_rule_id = azurerm_monitor_data_collection_rule.windows_v2[0].id
  depends_on              = [azurerm_virtual_machine_extension.windows_v2]
}
