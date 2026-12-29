# Opt-in: the APP system-assigned identity may manipulate lab objects only.
# TEST and lab-reports receive no grant. No account key or tenant-wide role.
variable "enable_blob_lab_rbac" {
  description = "Grant the APP managed identity Storage Blob Data Contributor on lab-data only after approval."
  type        = bool
  default     = false
}

resource "azurerm_role_assignment" "app_blob_data" {
  count                            = var.enable_blob_lab_rbac && var.enable_storage && var.enable_compute ? 1 : 0
  scope                            = azurerm_storage_container.lab["lab-data"].id
  role_definition_name             = "Storage Blob Data Contributor"
  principal_id                     = azurerm_linux_virtual_machine.vm["app"].identity[0].principal_id
  principal_type                   = "ServicePrincipal"
  skip_service_principal_aad_check = true
}
