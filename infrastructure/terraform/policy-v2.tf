# Opt-in governance audit at the laboratory resource-group boundary.
# No remediation task, managed identity, subscription-wide assignment or Deny effect.
variable "enable_v2_policy_audit" {
  description = "Enable three approved Azure built-in policies in Audit mode at the lab resource group."
  type        = bool
  default     = false
}

locals {
  v2_audit_policies = var.enable_v2_policy_audit ? {
    "audit-v2-storage-tls" = "Secure transfer to storage accounts should be enabled"
    "audit-v2-blob-public" = "Storage account public access should be disallowed"
    "audit-v2-shared-key"  = "Storage accounts should prevent shared key access"
  } : {}
}

data "azurerm_policy_definition" "v2_audit" {
  for_each     = local.v2_audit_policies
  display_name = each.value
}

resource "azurerm_resource_group_policy_assignment" "v2_audit" {
  for_each             = local.v2_audit_policies
  name                 = each.key
  display_name         = "SOC G3 V2 - ${each.value} (Audit)"
  description          = "Read-only compliance evaluation for lab storage, no remediation or blocking."
  policy_definition_id = data.azurerm_policy_definition.v2_audit[each.key].id
  resource_group_id    = azurerm_resource_group.lab.id
  enforce              = true
  parameters           = jsonencode({ effect = { value = "Audit" } })

  lifecycle {
    precondition {
      condition = (
        data.azurerm_policy_definition.v2_audit[each.key].policy_type == "BuiltIn" &&
        contains(try(jsondecode(data.azurerm_policy_definition.v2_audit[each.key].parameters).effect.allowedValues, []), "Audit")
      )
      error_message = "Expected a Microsoft built-in definition that explicitly supports Audit."
    }
  }
}
