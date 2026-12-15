variable "region" {
  description = "Region for every resource in the lab."
  type        = string
  default     = "us-east-1"
}

variable "router_instance_type" {
  description = "The simulated data-centre router (Graviton). t4g.small has room for strongSwan, FRR and dnsmasq."
  type        = string
  default     = "t4g.small"
}

variable "dc_asn" {
  description = "BGP ASN of Halcyon's data-centre router."
  type        = number
  default     = 65010
}

variable "tgw_asn" {
  description = "Amazon-side BGP ASN of the transit gateway."
  type        = number
  default     = 64520
}

variable "dx_gateway_asn" {
  description = "Amazon-side ASN of the Direct Connect gateway (must differ from the transit gateway's)."
  type        = number
  default     = 64512
}

# ---------------------------------------------------------------- gates
variable "enable_dx_resources" {
  description = "Create a Direct Connect gateway and associate it with the transit gateway (exhibit A). The association is a billed transit gateway attachment and takes 10-20 minutes each way. No transit VIF: that needs a physical connection."
  type        = bool
  default     = false
}

variable "enable_profile" {
  description = "Route 53 Profile with the forwarding rule and the private zone, associated with the dev VPC and shared with RAM (exhibit F). About $0.75 an hour per account."
  type        = bool
  default     = true
}

variable "profile_share_principal" {
  description = "Optional account ID or Organization ARN to share the Profile with. Empty = the share exists with no principals."
  type        = string
  default     = ""
}

variable "enable_archive_sync" {
  description = "Lambda that copies archive documents over the hybrid link into S3 (the Knowledge Base data source)."
  type        = bool
  default     = true
}

variable "enable_archive_kb" {
  description = "Bedrock Knowledge Base on the archive copy (exhibit G). Needs Bedrock model quota in the account."
  type        = bool
  default     = false
}

variable "embedding_model_id" {
  description = "Embedding model for the Knowledge Base."
  type        = string
  default     = "amazon.titan-embed-text-v2:0"
}

variable "embedding_dimension" {
  description = "Vector dimension of the embedding model."
  type        = number
  default     = 1024
}
