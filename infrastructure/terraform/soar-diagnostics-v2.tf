# V2: export runtime metadata for the three existing Consumption SOAR workflows.
variable "enable_v2_soar_diagnostics" {
  type        = bool
  default     = false
  description = "Enable approved WorkflowRuntime diagnostics on the three existing lab Logic Apps."
}

resource "azurerm_monitor_diagnostic_setting" "soar_v2" {
  for_each = var.enable_v2_soar_diagnostics ? local.soar_playbooks : toset([])
  name     = "diag-${var.project_name}-v2-${each.key}"
  # Overlay on existing workflows. The preparation script validates live IDs
  # first; avoid pulling unrelated workflow/connector drift into this plan.
  # Deploy the base workflows before enabling this optional overlay.
  target_resource_id         = "${azurerm_resource_group.lab.id}/providers/Microsoft.Logic/workflows/la-${var.project_name}-${each.key}"
  log_analytics_workspace_id = azurerm_log_analytics_workspace.soc[0].id
  enabled_log {
    category = "WorkflowRuntime"
  }
}
