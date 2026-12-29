# Opt-in: two Linux VMs with explicit Standard IPv4 for outbound connectivity.
# APP has no authorized public inbound traffic: only SSH and web from TEST.
locals {
  vm_specs = var.enable_compute ? {
    app = {
      subnet    = azurerm_subnet.app.id
      private   = local.app_private_ip
      size      = var.app_vm_size
      disk_size = 64
    }
    test = {
      subnet    = azurerm_subnet.test.id
      private   = local.test_private_ip
      size      = var.test_vm_size
      disk_size = 32
    }
  } : {}
}

resource "azurerm_public_ip" "vm" {
  for_each            = local.vm_specs
  name                = "pip-${each.key}-${var.project_name}"
  location            = azurerm_resource_group.lab.location
  resource_group_name = azurerm_resource_group.lab.name
  allocation_method   = "Static"
  sku                 = "Standard"
  tags                = local.tags
}

resource "azurerm_network_interface" "vm" {
  for_each            = local.vm_specs
  name                = "nic-${each.key}-${var.project_name}"
  location            = azurerm_resource_group.lab.location
  resource_group_name = azurerm_resource_group.lab.name
  tags                = local.tags

  ip_configuration {
    name                          = "primary"
    subnet_id                     = each.value.subnet
    private_ip_address_allocation = "Static"
    private_ip_address            = each.value.private
    public_ip_address_id          = azurerm_public_ip.vm[each.key].id
  }
  # NSGs must be attached before NICs/VMs become reachable.
  depends_on = [azurerm_subnet_network_security_group_association.app, azurerm_subnet_network_security_group_association.test]
}

resource "azurerm_linux_virtual_machine" "vm" {
  for_each                        = local.vm_specs
  name                            = "vm-${each.key}-${var.project_name}"
  computer_name                   = "soc-${each.key}"
  resource_group_name             = azurerm_resource_group.lab.name
  location                        = azurerm_resource_group.lab.location
  size                            = each.value.size
  admin_username                  = "azureuser"
  disable_password_authentication = true
  network_interface_ids           = [azurerm_network_interface.vm[each.key].id]
  tags                            = merge(local.tags, { role = each.key })

  admin_ssh_key {
    username   = "azureuser"
    public_key = var.admin_ssh_public_key
  }

  os_disk {
    caching              = "ReadWrite"
    storage_account_type = "StandardSSD_LRS"
    disk_size_gb         = each.value.disk_size
  }

  source_image_reference {
    publisher = "Canonical"
    offer     = "0001-com-ubuntu-server-jammy"
    sku       = "22_04-lts-gen2"
    version   = var.ubuntu_image_version
  }

  identity {
    type         = each.key == "test" && local.keyvault_v2_enabled ? "SystemAssigned, UserAssigned" : "SystemAssigned"
    identity_ids = each.key == "test" && local.keyvault_v2_enabled ? [for id in azurerm_user_assigned_identity.kv_v2 : id.id] : null
  }

  lifecycle {
    precondition {
      condition     = length(trimspace(var.admin_ssh_public_key)) > 0 && !startswith(var.admin_cidr, "203.0.113.") && var.admin_cidr != "0.0.0.0/32" && var.app_vm_size != "" && var.test_vm_size != "" && var.ubuntu_image_version != ""
      error_message = "Compute requires a real administrator IPv4 /32, an SSH public key, verified VM sizes and a verified Ubuntu image version."
    }
  }
}
