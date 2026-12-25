variable "region" {
  type    = string
  default = "us-east-1"
}

variable "model_url" {
  description = "An open model in GGUF format. It runs inside the task, so no Bedrock quota is needed."
  type        = string
  default     = "https://huggingface.co/Qwen/Qwen2.5-1.5B-Instruct-GGUF/resolve/main/qwen2.5-1.5b-instruct-q4_k_m.gguf"
}

variable "model_name" {
  type    = string
  default = "qwen2.5-1.5b"
}

variable "promise_seconds" {
  description = "What the adjusters were promised. The canary, the alarm and the objective all use it."
  type        = number
  default     = 6
}

variable "enable_managed_grafana" {
  description = "Amazon Managed Grafana. Needs IAM Identity Center in the organization, and is billed per editor per month."
  type        = bool
  default     = false
}

variable "enable_ops_agent" {
  description = "AWS Ops Agent (formerly DevOps Agent), which CloudWatch now uses for investigations. Billed per second of work after the free trial."
  type        = bool
  default     = false
}
