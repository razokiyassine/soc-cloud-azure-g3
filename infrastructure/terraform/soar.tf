# Three consumption workflows. Explicit opt-in; no permanent broad Azure roles.
variable "enable_soc_soar" {
  description = "Deploy the three approved manual lab incident-response workflows."
  type        = bool
  default     = false
}

# The operator authorizes Outlook interactively once. Capture only the live
# connector reference and action configuration in ignored local tfvars.
variable "soar_outlook" {
  description = "Optional existing, authorized Outlook action and connection metadata. Populate with sync-soar-outlook.ps1; never publish tfvars."
  type = object({
    action_name     = string
    action_json     = string
    connection_json = string
    definition_json = string
  })
  sensitive = true
  default   = null
}

locals {
  soar_playbooks       = var.enable_soc_soar && var.enable_sentinel ? toset(["notify", "ticket", "containment"]) : toset([])
  soar_outlook_enabled = nonsensitive(var.soar_outlook != null)
}

resource "azurerm_logic_app_workflow" "soar" {
  for_each            = local.soar_playbooks
  name                = "la-${var.project_name}-${each.key}"
  location            = azurerm_resource_group.lab.location
  resource_group_name = azurerm_resource_group.lab.name
  enabled             = true
  workflow_parameters = each.key == "notify" && local.soar_outlook_enabled ? { "$connections" = var.soar_outlook.definition_json } : {}
  parameters          = each.key == "notify" && local.soar_outlook_enabled ? { "$connections" = var.soar_outlook.connection_json } : {}
  tags                = local.tags
  identity {
    type = "SystemAssigned"
  }
}

resource "azurerm_role_assignment" "soar_incidents" {
  for_each                         = local.soar_playbooks
  scope                            = azurerm_log_analytics_workspace.soc[0].id
  role_definition_name             = "Microsoft Sentinel Responder"
  principal_id                     = azurerm_logic_app_workflow.soar[each.key].identity[0].principal_id
  principal_type                   = "ServicePrincipal"
  skip_service_principal_aad_check = true
}

# Unlike Network Contributor, this role cannot delete or modify the NSG itself,
# other Azure resources or any role assignments. Assigned only to APP NSG.
resource "azurerm_role_definition" "soar_nsg_rules" {
  count       = contains(local.soar_playbooks, "containment") ? 1 : 0
  name        = "${var.project_name}-SOAR-NSG-rule-operator"
  scope       = azurerm_resource_group.lab.id
  description = "Read APP NSG and create/remove its security rules; assigned only on APP NSG."
  permissions {
    actions = [
      "Microsoft.Network/networkSecurityGroups/read",
      "Microsoft.Network/networkSecurityGroups/securityRules/read",
      "Microsoft.Network/networkSecurityGroups/securityRules/write",
      "Microsoft.Network/networkSecurityGroups/securityRules/delete"
    ]
  }
  assignable_scopes = [azurerm_resource_group.lab.id]
}

resource "azurerm_role_assignment" "soar_nsg" {
  count                            = contains(local.soar_playbooks, "containment") ? 1 : 0
  scope                            = azurerm_network_security_group.app.id
  role_definition_id               = azurerm_role_definition.soar_nsg_rules[0].role_definition_resource_id
  principal_id                     = azurerm_logic_app_workflow.soar["containment"].identity[0].principal_id
  principal_type                   = "ServicePrincipal"
  skip_service_principal_aad_check = true
}

# HTTPS SAS URL is held only in ignored state; never output or publish it.
# The authorized analyst invokes it from an authenticated Azure CLI session.
resource "azurerm_logic_app_trigger_http_request" "incident" {
  for_each     = local.soar_playbooks
  name         = "manual"
  logic_app_id = azurerm_logic_app_workflow.soar[each.key].id
  method       = "POST"
  schema = jsonencode({
    type = "object"
    properties = {
      incident_id    = { type = "string", pattern = "^[0-9a-fA-F-]{36}$" }
      human_approval = { type = "boolean" }
    }
    required             = ["incident_id", "human_approval"]
    additionalProperties = false
  })
}

resource "azurerm_logic_app_action_custom" "response" {
  for_each     = local.soar_playbooks
  name         = "Handle_incident"
  logic_app_id = azurerm_logic_app_workflow.soar[each.key].id
  body = templatefile("${path.module}/../../soar/handle-incident.json.tftpl", {
    workspace_id  = azurerm_log_analytics_workspace.soc[0].id
    approval_gate = each.key == "containment" ? "true" : "false"
    actions_json = jsonencode(merge(
      jsondecode(templatefile("${path.module}/../../soar/${each.key}.json.tftpl", {
        workspace_id = azurerm_log_analytics_workspace.soc[0].id
        nsg_id       = azurerm_network_security_group.app.id
        test_ip      = local.test_private_ip
        app_ip       = local.app_private_ip
      })),
      each.key == "notify" && local.soar_outlook_enabled ? { (var.soar_outlook.action_name) = jsondecode(var.soar_outlook.action_json) } : {}
    ))
  })
  depends_on = [azurerm_logic_app_trigger_http_request.incident, azurerm_role_assignment.soar_incidents, azurerm_role_assignment.soar_nsg]
}
