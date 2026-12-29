output "resource_group_name" {
  description = "Dedicated lab resource group."
  value       = azurerm_resource_group.lab.name
}

output "virtual_network_name" {
  description = "Lab VNet name."
  value       = azurerm_virtual_network.lab.name
}

output "app_subnet_id" {
  description = "APP subnet ARM ID."
  value       = azurerm_subnet.app.id
}

output "test_subnet_id" {
  description = "TEST subnet ARM ID."
  value       = azurerm_subnet.test.id
}

output "planned_private_ips" {
  description = "Static addresses reserved by convention for the later VM deployment."
  value = {
    app  = local.app_private_ip
    test = local.test_private_ip
  }
}

output "log_analytics_workspace_name" {
  description = "Workspace name when enabled (not a secret)."
  value       = try(azurerm_log_analytics_workspace.soc[0].name, null)
}

output "storage_account_name" {
  description = "Storage account name when enabled (not a secret)."
  value       = try(azurerm_storage_account.lab[0].name, null)
}

output "test_public_ip" {
  description = "TEST administration/jump host public IPv4 (when compute is enabled)."
  value       = try(azurerm_public_ip.vm["test"].ip_address, null)
}

output "vm_names" {
  description = "Names of deployed lab VMs."
  value       = { for role, vm in azurerm_linux_virtual_machine.vm : role => vm.name }
}
