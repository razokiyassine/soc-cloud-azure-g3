# Opt-in, isolated J1 experiment. No changes to existing V1 Blob data or roles.
variable "enable_v2_abac" {
  description = "Enable the approved V2 ABAC demonstration on a dedicated private container."
  type        = bool
  default     = false
}

locals {
  abac_v2_enabled = var.enable_v2_abac && var.enable_compute && var.enable_storage
}

resource "azurerm_storage_container" "abac_v2" {
  count                 = local.abac_v2_enabled ? 1 : 0
  name                  = "lab-abac-v2"
  storage_account_id    = azurerm_storage_account.lab[0].id
  container_access_type = "private"
}

# APP can prepare the two fictitious demonstration documents in this container.
resource "azurerm_role_assignment" "abac_v2_app_writer" {
  count                            = local.abac_v2_enabled ? 1 : 0
  scope                            = azurerm_storage_container.abac_v2[0].id
  role_definition_name             = "Storage Blob Data Contributor"
  principal_id                     = azurerm_linux_virtual_machine.vm["app"].identity[0].principal_id
  principal_type                   = "ServicePrincipal"
  skip_service_principal_aad_check = true
}

# TEST can GET only allowed/* blobs, and list only with an allowed/ prefix.
# The Reader role has no blob write or delete data action. No tenant role is granted.
resource "azurerm_role_assignment" "abac_v2_test_reader" {
  count                            = local.abac_v2_enabled ? 1 : 0
  scope                            = azurerm_storage_container.abac_v2[0].id
  role_definition_name             = "Storage Blob Data Reader"
  principal_id                     = azurerm_linux_virtual_machine.vm["test"].identity[0].principal_id
  principal_type                   = "ServicePrincipal"
  skip_service_principal_aad_check = true
  condition_version                = "2.0"
  # Conditions based on the documented Azure Blob read/list suboperations.
  # The assignment scope already restricts the container.
  condition = <<-CONDITION
    (
      (!(ActionMatches{'Microsoft.Storage/storageAccounts/blobServices/containers/blobs/read'} AND NOT SubOperationMatches{'Blob.List'}))
      OR
      (@Resource[Microsoft.Storage/storageAccounts/blobServices/containers/blobs:path] StringLike 'allowed/*')
    )
    AND
    (
      (!(ActionMatches{'Microsoft.Storage/storageAccounts/blobServices/containers/blobs/read'} AND SubOperationMatches{'Blob.List'}))
      OR
      (@Request[Microsoft.Storage/storageAccounts/blobServices/containers/blobs:prefix] StringStartsWith 'allowed/')
    )
  CONDITION
}
