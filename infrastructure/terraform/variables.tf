variable "location" {
  description = "Azure region validated for the student subscription, compute quotas and all services."
  type        = string

  validation {
    condition     = can(regex("^[a-z0-9]+$", var.location))
    error_message = "Use an Azure region name such as francecentral (only after verification)."
  }
}

variable "admin_cidr" {
  description = "Public IPv4 address of the authorized administrator as a /32. Never use 0.0.0.0/0."
  type        = string

  validation {
    condition     = can(cidrhost(var.admin_cidr, 0)) && can(regex("^([0-9]{1,3}\\.){3}[0-9]{1,3}/32$", var.admin_cidr))
    error_message = "Administration is restricted to a single IPv4 /32, for example 203.0.113.4/32."
  }
}

variable "project_name" {
  description = "Stable project identifier."
  type        = string
  default     = "soc-cloud-g3"

  validation {
    condition     = can(regex("^[a-z0-9][a-z0-9-]{2,29}$", var.project_name))
    error_message = "Use a lowercase project identifier with letters, digits and hyphens."
  }
}

variable "owner" {
  description = "Non-sensitive ownership label. Do not use a personal email address."
  type        = string
  default     = "emsi-g3"

  validation {
    condition     = length(trimspace(var.owner)) > 0
    error_message = "An owner tag is required."
  }
}

variable "enable_monitoring" {
  description = "Enable Log Analytics only after confirming costs and region availability."
  type        = bool
  default     = false
}

variable "enable_sentinel" {
  description = "Enable the Sentinel SIEM only after approval and trial/billing verification."
  type        = bool
  default     = false
}

variable "enable_activity_log_export" {
  description = "Export subscription Activity Logs after confirming the approved scope and permissions."
  type        = bool
  default     = false
}

variable "enable_storage" {
  description = "Create restricted Blob Storage after budget approval."
  type        = bool
  default     = false
}

variable "daily_log_cap_gb" {
  description = "Emergency ingestion cap in GB/day, not an exact spend limit. A hit may interrupt security monitoring."
  type        = number
  default     = 1

  validation {
    condition     = var.daily_log_cap_gb > 0 && var.daily_log_cap_gb <= 5
    error_message = "Choose a positive daily cap up to 5 GB for this educational lab."
  }
}

variable "enable_compute" {
  description = "Explicit approval to create both VMs, disks and two public IPv4 addresses."
  type        = bool
  default     = false
}

variable "app_vm_size" {
  description = "Verified SKU for APP, at least 8 GiB RAM (empty until verified)."
  type        = string
  default     = ""
}

variable "test_vm_size" {
  description = "Verified SKU for TEST, at least 4 GiB RAM (empty until verified)."
  type        = string
  default     = ""
}

variable "ubuntu_image_version" {
  description = "Verified Ubuntu 22.04 Gen2 marketplace image version, pinned after regional lookup."
  type        = string
  default     = ""
}

variable "admin_ssh_public_key" {
  description = "User SSH PUBLIC key only. Never paste a private key in Terraform."
  type        = string
  default     = ""
}
