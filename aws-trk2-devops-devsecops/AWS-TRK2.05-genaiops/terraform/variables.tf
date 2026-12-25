variable "region" {
  type    = string
  default = "us-east-1"
}

variable "enable_sagemaker_endpoint" {
  description = "Host the open model on a SageMaker instance (ml.c5.xlarge, billed per hour). Off: the agent uses Amazon Bedrock."
  type        = bool
  default     = false
}

variable "bedrock_model_id" {
  description = "Used by the agent when the endpoint is off, and by the judge."
  type        = string
  default     = "amazon.nova-lite-v1:0"
}
