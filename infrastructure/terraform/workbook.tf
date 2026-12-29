# Read-only SOC dashboard. No new ingestion source or additional workspace.
variable "enable_soc_workbook" {
  description = "Create the SOC workbook after real query preflight and plan approval."
  type        = bool
  default     = false
}

locals {
  workbook_queries = jsondecode(file("${path.module}/../../dashboard/queries.json"))
}

resource "azurerm_application_insights_workbook" "soc" {
  count               = var.enable_soc_workbook && var.enable_sentinel ? 1 : 0
  name                = "bb44a83c-ba85-4897-a5a8-00a1b01ce301"
  display_name        = "SOC Cloud G3 - Supervision et incidents"
  description         = "Inventaire, sante, collecte, alertes et incidents du laboratoire G3. Donnees reelles des dernieres 24 heures."
  location            = azurerm_resource_group.lab.location
  resource_group_name = azurerm_resource_group.lab.name
  category            = "sentinel"
  source_id           = lower(azurerm_log_analytics_workspace.soc[0].id)
  tags                = local.tags
  data_json = jsonencode({
    version = "Notebook/1.0"
    items = concat([
      { type = 1, name = "intro", content = { json = "# SOC Cloud G3\nSupervision du laboratoire Azure - donnees reelles, fenetre glissante de 24 heures. Une alerte est un signal a examiner, pas une attaque confirmee." } }
      ], [for q in local.workbook_queries : {
        type = 3
        name = q.id
        content = {
          version                 = "KqlItem/1.0"
          title                   = q.title
          query                   = q.query
          size                    = 1
          queryType               = 0
          resourceType            = "microsoft.operationalinsights/workspaces"
          crossComponentResources = [azurerm_log_analytics_workspace.soc[0].id]
          visualization           = q.visualization
          timeContext             = { durationMs = 86400000 }
        }
    }])
    fallbackResourceIds = [azurerm_log_analytics_workspace.soc[0].id]
  })
  depends_on = [azurerm_sentinel_log_analytics_workspace_onboarding.soc]
}
