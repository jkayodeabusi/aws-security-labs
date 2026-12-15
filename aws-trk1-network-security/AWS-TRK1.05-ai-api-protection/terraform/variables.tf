variable "model_id" {
  description = "Bedrock model behind /inference. Without model quota the function answers with a labelled stand-in and still counts estimated cost."
  type        = string
  default     = "us.amazon.nova-lite-v1:0"
}

variable "rate_limit_per_ip" {
  description = "WAF rate-based rule: requests per IP per 60 seconds."
  type        = number
  default     = 100
}

variable "rate_limit_per_key" {
  description = "WAF rate-based rule: requests per API key per 60 seconds (bots rotate IPs, not keys)."
  type        = number
  default     = 150
}

variable "spend_alarm_usd_per_5min" {
  description = "Estimated inference spend in 5 minutes that trips the circuit breaker."
  type        = number
  default     = 0.04 # above normal customer traffic (~$0.0225 per 5 min in the lab), below customer + a leaked key
}

variable "breaker_floor" {
  description = "Requests per second per API key the breaker leaves when it trips (never 0: paying customers keep a lane)."
  type        = number
  default     = 1
}

variable "approved_domains" {
  description = "The only names the research notebook may reach (DNS Firewall and Network Firewall). Exact names, not *.amazonaws.com: an attacker's S3 bucket is also under amazonaws.com."
  type        = list(string)
  default = [
    "bedrock-runtime.us-east-1.amazonaws.com",
    "ssm.us-east-1.amazonaws.com",
    "ssmmessages.us-east-1.amazonaws.com",
    "ec2messages.us-east-1.amazonaws.com",
  ]
}

# ---------------------------------------------------------------- gates
variable "enable_door2" {
  description = "Research VPC + notebook host, transit gateway, inspection VPC with Network Firewall and NAT, DNS Firewall. The biggest hourly cost (firewall endpoint ≈ $0.395/h)."
  type        = bool
  default     = true
}

variable "break_bypass" {
  description = "Stress the proof: give the research VPC its own internet gateway route around the firewall, for Network Access Analyzer to find."
  type        = bool
  default     = false
}

variable "enable_gwlb_appliance" {
  description = "Gateway Load Balancer with a Linux GENEVE stand-in appliance and a probe subnet routed through it."
  type        = bool
  default     = false
}

variable "enable_shield_advanced" {
  description = "Never in this lab: $3,000 a month with a one-year commitment. The variable exists so the decision is explicit."
  type        = bool
  default     = false
  validation {
    condition     = var.enable_shield_advanced == false
    error_message = "Shield Advanced is a $3,000/month, 1-year commitment. Decide it with finance, not in a lab."
  }
}
