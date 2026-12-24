variable "ci_monthly_budget" {
  description = "Monthly CI budget in the OCI rate card currency. Use 20000 for KRW billing."
  type        = number
  nullable    = false

  validation {
    condition     = var.ci_monthly_budget > 0 && floor(var.ci_monthly_budget) == var.ci_monthly_budget
    error_message = "ci_monthly_budget must be a positive whole number."
  }
}

variable "ci_budget_recipient" {
  description = "Email address for actual CI spending alerts."
  type        = string
  sensitive   = true
  nullable    = false

  validation {
    condition     = can(regex("^[^@[:space:],]+@[^@[:space:],]+[.][^@[:space:],]+$", var.ci_budget_recipient))
    error_message = "ci_budget_recipient must be a single email address."
  }
}

resource "oci_budget_budget" "ci" {
  compartment_id = var.compartment_id
  display_name   = "squarek8s-ci"
  amount         = var.ci_monthly_budget
  reset_period   = "MONTHLY"
  target_type    = "COMPARTMENT"
  targets        = [oci_identity_compartment.ci.id]
  freeform_tags  = local.tags
}

resource "oci_budget_alert_rule" "ci" {
  for_each = toset(["25", "50", "100"])

  budget_id      = oci_budget_budget.ci.id
  display_name   = "squarek8s-ci-actual-${each.value}"
  type           = "ACTUAL"
  threshold_type = "PERCENTAGE"
  threshold      = tonumber(each.value)
  recipients     = var.ci_budget_recipient
  freeform_tags  = local.tags
}
