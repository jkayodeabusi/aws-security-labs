variable "region" {
  type    = string
  default = "us-east-1"
}

variable "allowed_cidr" {
  description = "Who may reach the load balancers. Use your own public address with /32."
  type        = string
  validation {
    condition     = can(cidrhost(var.allowed_cidr, 0)) && var.allowed_cidr != "0.0.0.0/0"
    error_message = "Give a specific CIDR, for example 203.0.113.10/32. This lab isn't meant to be open to everyone."
  }
}

variable "server_count" {
  description = "Servers in the Auto Scaling group. With 4, the first checkpoint (25%) is one server."
  type        = number
  default     = 4
}

variable "bedrock_model_id" {
  description = "The model named in the prompt configuration."
  type        = string
  default     = "amazon.nova-micro-v1:0"
}
