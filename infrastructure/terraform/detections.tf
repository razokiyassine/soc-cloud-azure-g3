# Explicit opt-in by rule ID; keep disabled unless actual KQL is validated.
variable "enabled_detection_ids" {
  description = "IDs of the catalog rules approved for Sentinel deployment."
  type        = set(string)
  default     = []
  validation {
    condition     = alltrue([for id in var.enabled_detection_ids : can(regex("^R(0[1-9]|1[0-7]|2[23567])$", id))])
    error_message = "Select validated catalog IDs R01-R17, R22, R23, R25, R26 or R27."
  }
}

locals {
  detection_catalog = jsondecode(file("${path.module}/../../detections/catalog.json")).rules
  detection_rules = {
    for rule in local.detection_catalog : rule.id => rule
    if var.enable_sentinel && contains(var.enabled_detection_ids, rule.id)
  }
}

resource "azurerm_sentinel_alert_rule_scheduled" "lab" {
  for_each                   = local.detection_rules
  name                       = each.value.guid
  log_analytics_workspace_id = azurerm_log_analytics_workspace.soc[0].id
  display_name               = "SOC-G3 ${each.key} - ${each.value.name}"
  # This Azure API accepts only parent technique IDs (T####). Preserve the
  # precise sub-technique in the rule description and source catalog.
  description          = anytrue([for t in each.value.techniques : strcontains(t, ".")]) ? "${each.value.description} ATT&CK detailed mapping: ${join(", ", each.value.current_attack)}." : each.value.description
  severity             = each.value.severity
  query                = file("${path.module}/../../detections/${each.value.query_file}")
  query_frequency      = "PT5M"
  query_period         = each.key == "R27" ? "P2D" : "PT15M"
  trigger_operator     = "GreaterThan"
  trigger_threshold    = 0
  enabled              = true
  tactics              = each.value.tactics
  techniques           = distinct([for t in each.value.techniques : split(".", t)[0]])
  suppression_enabled  = true
  suppression_duration = "PT15M"

  event_grouping {
    aggregation_method = "SingleAlert"
  }

  incident {
    create_incident_enabled = true
    grouping {
      enabled = false
    }
  }

  dynamic "entity_mapping" {
    for_each = each.value.ip_column != "" ? [each.value.ip_column] : []
    content {
      entity_type = "IP"
      field_mapping {
        identifier  = "Address"
        column_name = entity_mapping.value
      }
    }
  }

  dynamic "entity_mapping" {
    for_each = try(each.value.host_column, "") != "" ? [each.value.host_column] : []
    content {
      entity_type = "Host"
      field_mapping {
        identifier  = "HostName"
        column_name = entity_mapping.value
      }
    }
  }

  depends_on = [azurerm_sentinel_log_analytics_workspace_onboarding.soc]
}
