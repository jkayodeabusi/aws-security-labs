variable "zone_name" {
  description = "Public hosted zone the lab creates. Nobody needs to own it: the lab asks the zone's own name servers directly. Use a domain you own (and set the registrar's NS and DS records) to make it public."
  type        = string
  default     = "hailwatch-lab.example" # reserved for examples (RFC 2606): nobody can own it
}

variable "insurers" {
  description = "Insurer -> monthly token allowance. Small on purpose, so insurer-c hits its limit in a few calls."
  type        = map(number)
  default     = { "insurer-a" = 100000, "insurer-b" = 500000, "insurer-c" = 1200 }
}

variable "model_id" {
  description = "Bedrock model for the streamed assessment. If the account has no quota, the function streams a labelled stand-in answer."
  type        = string
  default     = "us.amazon.nova-lite-v1:0"
}

# ---------------------------------------------------------------- gates (cheap ones on, the rest off)
variable "enable_second_region" {
  description = "Region B (us-west-2): VPC, ALB, NLB, API, ledger replica, Route 53 latency record. Needed for the failover test."
  type        = bool
  default     = true
}

variable "enable_global_accelerator" {
  description = "Two static anycast IPs for partner traffic, endpoint groups in both Regions. $0.025 an hour plus data transfer premium."
  type        = bool
  default     = false
}

variable "enable_dnssec" {
  description = "Sign the test zone (KMS key-signing key). The DS record at a registrar is a documented step only."
  type        = bool
  default     = true
}

variable "enable_internet_monitor" {
  description = "CloudWatch Internet Monitor on the CloudFront distribution. Data takes time to build up."
  type        = bool
  default     = false
}

variable "enable_network_monitor" {
  description = "Network Synthetic Monitor: TCP probe from Region A to the partner path (Region B's NLB static IPs). Needs the second Region."
  type        = bool
  default     = false
}

# ---------------------------------------------------------------- stress test and scenarios
variable "fail_region_a" {
  description = "Stress test: Region A's app reports unhealthy (API health route and ALB health check)."
  type        = bool
  default     = false
}

variable "slow_backend_ms" {
  description = "Scenario H: Region A's app adds this many milliseconds (the slowdown is inside HailWatch)."
  type        = number
  default     = 0
}

variable "partner_path_broken" {
  description = "Scenario I: the synthetic probe's partner address becomes unreachable (an address nobody answers on)."
  type        = bool
  default     = false
}
