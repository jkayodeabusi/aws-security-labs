variable "region" {
  type    = string
  default = "us-east-1"
}

variable "workloads_ou_id" {
  type        = string
  description = "The OU whose accounts get the baseline (development and production), e.g. ou-abcd-12345678."
}

variable "dev_account_id" {
  type        = string
  description = "The development account, where the exits are tried and the Service Catalog portfolio lives."
}

variable "admin_role_name" {
  type    = string
  default = "OrganizationAccountAccessRole"
}

variable "hook_failure_mode" {
  type        = string
  default     = "FAIL"
  description = "FAIL blocks a resource that breaks a rule; WARN lets it through and records the result. Start new rules on WARN."
  validation {
    condition     = contains(["FAIL", "WARN"], var.hook_failure_mode)
    error_message = "FAIL or WARN."
  }
}

variable "admin_cidrs" {
  type        = list(string)
  default     = ["10.60.0.0/24", "10.70.0.0/24"]
  description = "The only admin CIDRs the Service Catalog product accepts (Halcyon's offices, fictional)."
}
