terraform {
  required_version = ">= 1.6.0, < 2.0.0"

  required_providers {
    azurerm = {
      source  = "hashicorp/azurerm"
      version = "~> 5.16.0"
    }
  }
}

provider "azurerm" {
  features {
    key_vault {
      # Do not purge a soft-deleted vault automatically on lab cleanup.
      purge_soft_delete_on_destroy = false
    }
  }

  # Use ARM_SUBSCRIPTION_ID and the user's existing Azure CLI session.
  # Registration is deliberately explicit, never automatic for all providers.
  resource_provider_registrations = "none"
}
