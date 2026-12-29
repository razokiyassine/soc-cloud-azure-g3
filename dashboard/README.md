# SOC Cloud G3 - Workbook

Native Azure Monitor Workbook, category `sentinel`. The workbook uses the existing Log Analytics workspace, not a new data store. Its seven panels display actual data for the last 24 hours: agent inventory and health, log volumes, alerts by rule/severity, incident list, alert chronology, Blob operations, Azure management/IAM.

## Deployment and proof

1. Run `scripts/validation/check-workbook-queries.ps1` from the project root. Verify all seven queries against the live workspace.
2. In `infrastructure/terraform`, create a plan with `terraform plan -var="enable_soc_workbook=true" -out=tfplan-workbook`. Review the complete plan. Only the workbook creation and expected existing diagnostic drift may be proposed; stop if other changes appear.
3. After explicit approval, apply the saved plan. Persist the option with `scripts/setup/set-approved-options.ps1 -EnableWorkbook` from the root.
4. In Azure Portal, find `Monitor > Workbooks` or the workbook in `rg-soc-cloud-g3`, open `SOC Cloud G3 - Supervision et incidents`, and verify that all seven panels render real data. Collect relevant captures without secrets or personal identifiers.

The dashboard is read-only; a count of alerts is not a count of confirmed attacks. No threat intelligence or VNet flow data is claimed by this workbook. The V1 deployment and seven queries were verified in the original lab; the V2 dashboard extension was not verified.
