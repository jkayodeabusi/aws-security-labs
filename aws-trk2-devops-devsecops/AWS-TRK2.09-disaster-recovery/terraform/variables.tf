variable "primary" {
  type    = string
  default = "us-east-1"
}

variable "standby" {
  type    = string
  default = "us-west-2"
}

variable "domain" {
  description = "A made-up domain. .test never exists on the internet."
  type        = string
  default     = "halcyon.test"
}

variable "allowed_cidr" {
  description = "Your own public address, like 203.0.113.7/32. Nobody else can reach the lab."
  type        = string
  validation {
    condition     = can(cidrhost(var.allowed_cidr, 0)) && !endswith(var.allowed_cidr, "/0")
    error_message = "Give one address or a small range, not the whole internet."
  }
}

variable "enable_aurora_global" {
  description = "Cost gate: an Aurora global database in both Regions. Adds about 15 minutes, and it bills by the hour."
  type        = bool
  default     = false
}

variable "enable_drs" {
  description = "Cost gate: AWS Elastic Disaster Recovery for one old server. It bills per server and per hour."
  type        = bool
  default     = false
}
