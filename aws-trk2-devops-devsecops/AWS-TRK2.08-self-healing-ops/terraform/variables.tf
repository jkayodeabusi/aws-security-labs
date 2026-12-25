variable "region" {
  type    = string
  default = "us-east-1"
}

variable "enable_ops_agent" {
  description = "AWS Ops Agent (formerly DevOps Agent): an agent space that can read this account. Billed per second of work after the free trial."
  type        = bool
  default     = false
}

variable "slack_workspace_id" {
  description = "Optional. After you connect Slack in Amazon Q Developer in chat applications (formerly AWS Chatbot), alarms also go to this workspace."
  type        = string
  default     = ""
}

variable "slack_channel_id" {
  type    = string
  default = ""
}
