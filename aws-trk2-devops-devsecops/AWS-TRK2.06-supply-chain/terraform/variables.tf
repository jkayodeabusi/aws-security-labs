variable "region" {
  type    = string
  default = "us-east-1"
}

variable "enable_eks" {
  description = "Cost gate: the EKS control plane and its two nodes bill by the hour. The pipeline, signing and Lambda parts work without them."
  type        = bool
  default     = false
}

variable "allowed_cidr" {
  description = "Who may reach the Kubernetes API. Use your own public address with /32."
  type        = string
  validation {
    condition     = can(cidrhost(var.allowed_cidr, 0)) && var.allowed_cidr != "0.0.0.0/0"
    error_message = "Give a specific CIDR, for example 203.0.113.10/32."
  }
}

variable "console_admin_arn" {
  description = "Optional: the IAM user or role you use in the AWS console, so the EKS pages can show the pods."
  type        = string
  default     = ""
}

variable "kubernetes_version" {
  type    = string
  default = "1.36"
}

variable "bedrock_model_id" {
  type    = string
  default = "amazon.nova-micro-v1:0"
}
