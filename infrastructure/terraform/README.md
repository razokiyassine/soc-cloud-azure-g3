# Terraform â€” Azure lab foundation

Verified lab scope (23 December 2026): a dedicated resource group, VNet, two subnets and NSGs, two Ubuntu 22.04 VMs, Standard SSD disks, Standard IPv4 addresses, restricted Blob Storage, Log Analytics, Sentinel, Activity Log export, 15 scheduled detection rules, SOC Workbook and three Logic Apps. APP public inbound is denied. No NAT Gateway. The optional resources must be enabled explicitly in a private configuration for a fresh deployment, after reviewing the target subscription's permissions, region, quotas, costs and network design. AzureRM 5.16.0 is pinned in the lock file; the configuration passed local validation. See the realized architecture and validation history in `../../docs`.

## Security choices

- APP subnet: `10.42.10.0/24`, planned VM address `10.42.10.4`.
- TEST subnet: `10.42.20.0/24`, planned VM address `10.42.20.4`.
- TEST SSH from one administrator IPv4 `/32` only. APP SSH and private application TCP 30080 from the TEST VM only.
- Explicit deny for all other inbound traffic over both NSGs. Do not publish the vulnerable application.
- APP cannot initiate connections to TEST subnet; return traffic for established allowed sessions is stateful.
- Disable implicit outbound access on both subnets. The optional compute module proposes an explicit public IP per VM for outbound access; NSGs deny APP public inbound and restrict TEST SSH to one IPv4. Verify these flows and approve the second IP before deployment.
- Storage service endpoints for restricted Blob network access, with a default-deny firewall (not a Private Endpoint). Anonymous access and shared keys disabled. APP managed identity receives container-scoped data-plane RBAC; allowed and denied access verified.
- Activity Log export is subscription-wide; enable only after explicit scope approval. The proposed Log Analytics cap is not a spending cap.
- Keep `.terraform.lock.hcl` in version control; exclude `.terraform/`, actual tfvars, plans and state.
- Provider registration must be explicit. Azure CLI authentication, no permanent keys or service principal secrets in code.

## Fresh-environment validation (not a command to redeploy the existing lab)

In the user's PowerShell in the project root, once Azure CLI is authenticated, `Microsoft.Network` registered, the region and the administrator IP are verified:

```powershell
$env:ARM_SUBSCRIPTION_ID = az account show --query id -o tsv
Set-Location .\infrastructure\terraform
terraform fmt -recursive
terraform init
terraform validate
```

Copy `terraform.tfvars.example` to `terraform.tfvars` and enter the **real approved region and actual public administrator IPv4 `/32`**, never the illustrative values. The file is excluded by `.gitignore`.

```powershell
terraform plan -out tfplan
```

Read and approve the plan before any apply. Do not post the raw plan or state publicly. The existing lab has been applied and validated in successive approved stages; see `../../docs/deploiement.md` for the sequence. For a fresh environment, use its own authorized OAuth connection for Outlook and the workflow reconciliation procedure in `../../soar/README.md`. Never reuse the current lab's private tfvars, state, plan or connection identifiers. A plan removing the active email step must not be applied.

## Technical references

- https://registry.terraform.io/providers/hashicorp/azurerm/latest/docs
- https://registry.terraform.io/providers/hashicorp/azurerm/latest/docs/resources/subnet.html
- https://registry.terraform.io/providers/hashicorp/azurerm/latest/docs/resources/network_security_group.html
- https://learn.microsoft.com/en-us/azure/virtual-network/ip-services/default-outbound-access

## V2

See [V2 status](../../docs/14-etat-v2.md) and [reproduction guide](../../docs/deploiement.md) for optional resources, limitations and public naming placeholder.
