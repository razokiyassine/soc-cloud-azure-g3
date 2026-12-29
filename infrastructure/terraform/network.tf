locals {
  app_subnet_cidr  = "10.42.10.0/24"
  test_subnet_cidr = "10.42.20.0/24"
  app_private_ip   = "10.42.10.4"
  test_private_ip  = "10.42.20.4"

  tags = {
    project     = var.project_name
    owner       = var.owner
    environment = "lab"
    managed-by  = "terraform"
  }
}

resource "azurerm_resource_group" "lab" {
  name     = "rg-${var.project_name}"
  location = var.location
  tags     = local.tags
}

resource "azurerm_virtual_network" "lab" {
  name                = "vnet-${var.project_name}"
  location            = azurerm_resource_group.lab.location
  resource_group_name = azurerm_resource_group.lab.name
  address_space       = ["10.42.0.0/16"]
  tags                = local.tags
}

resource "azurerm_subnet" "app" {
  name                            = "snet-app"
  resource_group_name             = azurerm_resource_group.lab.name
  virtual_network_name            = azurerm_virtual_network.lab.name
  address_prefixes                = [local.app_subnet_cidr]
  default_outbound_access_enabled = false

  service_endpoint {
    service = "Microsoft.Storage"
  }
}

resource "azurerm_subnet" "test" {
  name                            = "snet-test"
  resource_group_name             = azurerm_resource_group.lab.name
  virtual_network_name            = azurerm_virtual_network.lab.name
  address_prefixes                = [local.test_subnet_cidr]
  default_outbound_access_enabled = false

  service_endpoint {
    service = "Microsoft.Storage"
  }
  dynamic "service_endpoint" {
    for_each = local.keyvault_v2_enabled ? ["Microsoft.KeyVault"] : []
    content {
      service = service_endpoint.value
    }
  }
}

resource "azurerm_network_security_group" "app" {
  name                = "nsg-app-${var.project_name}"
  location            = azurerm_resource_group.lab.location
  resource_group_name = azurerm_resource_group.lab.name
  tags                = local.tags

  security_rule {
    name                       = "Allow-SSH-from-TEST"
    priority                   = 100
    direction                  = "Inbound"
    access                     = "Allow"
    protocol                   = "Tcp"
    source_port_range          = "*"
    destination_port_range     = "22"
    source_address_prefix      = "${local.test_private_ip}/32"
    destination_address_prefix = "${local.app_private_ip}/32"
  }

  security_rule {
    name                       = "Allow-lab-web-from-TEST"
    priority                   = 110
    direction                  = "Inbound"
    access                     = "Allow"
    protocol                   = "Tcp"
    source_port_range          = "*"
    destination_port_range     = "30080"
    source_address_prefix      = "${local.test_private_ip}/32"
    destination_address_prefix = "${local.app_private_ip}/32"
  }

  security_rule {
    name                       = "Deny-other-inbound"
    priority                   = 4096
    direction                  = "Inbound"
    access                     = "Deny"
    protocol                   = "*"
    source_port_range          = "*"
    destination_port_range     = "*"
    source_address_prefix      = "*"
    destination_address_prefix = "*"
  }

  security_rule {
    name                       = "Deny-app-initiated-access-to-TEST"
    priority                   = 200
    direction                  = "Outbound"
    access                     = "Deny"
    protocol                   = "*"
    source_port_range          = "*"
    destination_port_range     = "*"
    source_address_prefix      = local.app_subnet_cidr
    destination_address_prefix = local.test_subnet_cidr
  }
}

resource "azurerm_network_security_group" "test" {
  name                = "nsg-test-${var.project_name}"
  location            = azurerm_resource_group.lab.location
  resource_group_name = azurerm_resource_group.lab.name
  tags                = local.tags

  security_rule {
    name                       = "Allow-SSH-from-administrator"
    priority                   = 100
    direction                  = "Inbound"
    access                     = "Allow"
    protocol                   = "Tcp"
    source_port_range          = "*"
    destination_port_range     = "22"
    source_address_prefix      = var.admin_cidr
    destination_address_prefix = "${local.test_private_ip}/32"
  }

  security_rule {
    name                       = "Deny-other-inbound"
    priority                   = 4096
    direction                  = "Inbound"
    access                     = "Deny"
    protocol                   = "*"
    source_port_range          = "*"
    destination_port_range     = "*"
    source_address_prefix      = "*"
    destination_address_prefix = "*"
  }
}

resource "azurerm_subnet_network_security_group_association" "app" {
  subnet_id                 = azurerm_subnet.app.id
  network_security_group_id = azurerm_network_security_group.app.id
}

resource "azurerm_subnet_network_security_group_association" "test" {
  subnet_id                 = azurerm_subnet.test.id
  network_security_group_id = azurerm_network_security_group.test.id
}
