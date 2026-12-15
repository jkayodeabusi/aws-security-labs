variable "region" {
  description = "Region to build in. Bedrock, Knowledge Bases and S3 Vectors must all be available there."
  type        = string
  default     = "us-east-1"
}

variable "az_count" {
  description = "How many Availability Zones to use (2 or 3). Each interface endpoint costs per AZ, per hour."
  type        = number
  default     = 2
  validation {
    condition     = var.az_count >= 2 && var.az_count <= 3
    error_message = "az_count must be 2 or 3 (the load balancers in the partner PrivateLink option need two AZs)."
  }
}

# ---------- addressing ----------
variable "enable_ipam" {
  description = "Allocate the VPC CIDR from a VPC IPAM pool (Advanced tier, about $0.00027 per active IP-hour). Set false if this account and region already has an IPAM."
  type        = bool
  default     = true
}

variable "ipam_pool_cidr" {
  description = "The private address space Halcyon's IPAM pool manages."
  type        = string
  default     = "10.40.0.0/14"
}

variable "vpc_cidr" {
  description = "VPC CIDR used only when enable_ipam = false."
  type        = string
  default     = "10.40.0.0/16"
}

# ---------- the 'before' picture ----------
variable "legacy_open_egress" {
  description = "Build Halcyon's OLD design for the before/after: public subnet, internet gateway, NAT gateway, default route and open egress. Costs NAT hourly + per GB. Leave false for the real lab."
  type        = bool
  default     = false
}

# ---------- guards that affect the whole account or region ----------
variable "enable_vpc_block_public_access" {
  description = "Turn on VPC Block Public Access (bidirectional) for the WHOLE REGION in this account. It also blocks internet traffic for every other VPC here. Use a sandbox account."
  type        = bool
  default     = false
}

variable "enable_bedrock_invocation_logging" {
  description = "Turn on Bedrock model invocation logging for the WHOLE REGION in this account (it replaces any existing setting)."
  type        = bool
  default     = false
}

# ---------- optional parts with their own cost ----------
variable "enable_traffic_mirroring" {
  description = "Add two EC2 instances (a claims worker and a sensor), Session Manager endpoints and a Traffic Mirroring session."
  type        = bool
  default     = false
}

variable "mirror_instance_type" {
  description = "Instance type for the mirroring source and sensor. Traffic Mirroring needs a supported (Nitro) type."
  type        = string
  default     = "m6i.large"
}

variable "enable_partner_privatelink" {
  description = "Publish the claims assistant as a PrivateLink endpoint service (NLB -> ALB -> Lambda) and consume it from a separate broker partner VPC."
  type        = bool
  default     = false
}

variable "partner_vpc_cidr" {
  description = "CIDR of the broker partner VPC. It can overlap Halcyon's: PrivateLink doesn't care."
  type        = string
  default     = "10.40.0.0/16"
}

# ---------- AI ----------
variable "embedding_model_id" {
  description = "Embedding model for the Knowledge Base. The index dimension below must match it."
  type        = string
  default     = "amazon.titan-embed-text-v2:0"
}

variable "embedding_dimension" {
  description = "Vector dimension of the embedding model."
  type        = number
  default     = 1024
}

variable "generation_model_id" {
  description = "Model that writes the answer. A plain model ID (amazon.nova-lite-v1:0) stays in this region. A cross-Region inference profile ID (us.amazon.nova-lite-v1:0) may process prompts in other regions: Design Room A is about that choice."
  type        = string
  default     = "amazon.nova-lite-v1:0"
}

variable "strict_endpoint_policies" {
  description = "Lock the Bedrock interface endpoints to this Knowledge Base and these models only. If 'ask' fails with an explicit deny from a VPC endpoint policy, set false and report it."
  type        = bool
  default     = true
}

# ---------- break it ----------
variable "break_remove_agent_endpoint" {
  description = "Break-it switch: delete the bedrock-agent-runtime endpoint and watch the assistant lose its only path to the Knowledge Base."
  type        = bool
  default     = false
}
