variable "region" {
  description = "Halcyon's home Region (Transit Gateway, VPC Lattice, servers, ECS)."
  type        = string
  default     = "us-east-1"
}

variable "west_region" {
  description = "The rival's second Region, used only with enable_cloud_wan (rival-west VPC + a core network edge)."
  type        = string
  default     = "us-west-2"
}

variable "name_prefix" {
  description = "Prefix for every resource name."
  type        = string
  default     = "halcyon-trk102"
}

variable "instance_type" {
  description = "Size of the small test servers (arm64 Amazon Linux 2023)."
  type        = string
  default     = "t4g.nano"
}

# ---------------------------------------------------------------- sharing
variable "share_principal" {
  description = "Optional RAM principal to share the Transit Gateway with: an Organization ARN, an OU ARN or a 12-digit account ID. Empty = create the share with no principals (the share is still shown in the console)."
  type        = string
  default     = ""
}

variable "ram_allow_external_principals" {
  description = "Allow sharing with accounts outside your Organization. Keep false unless share_principal is an account outside it."
  type        = bool
  default     = false
}

# ---------------------------------------------------------------- break it
variable "break_blackhole" {
  description = "BREAK IT (the day-one incident): add a static blackhole route for the rival's quotes range (10.46.0.0/16) in the prod route table. A static route wins over the propagated one, so the claims app can no longer reach the quotes service."
  type        = bool
  default     = false
}

# ---------------------------------------------------------------- options
variable "enable_service_connect" {
  description = "ECS Service Connect demo in the shared VPC: two public subnets + an internet gateway (for image pulls), a Cloud Map namespace and two Fargate services. About $0.03/hour."
  type        = bool
  default     = true
}

variable "enable_cloud_wan" {
  description = "AWS Cloud WAN: global network, core network with an edge in each of cloudwan_regions, prod/dev/shared segments, a rival-west VPC. About $0.50/hour per edge plus attachments. Creating a core network takes 20-30 minutes."
  type        = bool
  default     = false
}

variable "cloudwan_regions" {
  description = "Regions that get a core network edge. Add \"eu-west-1\" for the episode's three Regions (+$0.50/hour)."
  type        = list(string)
  default     = ["us-east-1", "us-west-2"]
}

variable "cloudwan_share_shared_with_dev" {
  description = "The policy change the episode Dry-Runs: share the shared-services segment with dev as well as prod. Apply it only after running the Dry Run in verify.sh."
  type        = bool
  default     = false
}

variable "stress_mistag" {
  description = "STRESS TEST (needs enable_cloud_wan): the dev VPC's Cloud WAN attachment is tagged segment=prod by mistake. The prod segment requires acceptance, so it waits in PENDING_ATTACHMENT_ACCEPTANCE and routes nowhere."
  type        = bool
  default     = false
}

variable "enable_flow_monitor" {
  description = "CloudWatch Network Flow Monitor (exhibit H): a NAT gateway in claims (so the agent can install and report), the agent on the probe through a Systems Manager association, a scope and a monitor claims -> rival_quotes. Read it with scripts/verify.sh flows. About $0.05/hour plus Flow Monitor charges."
  type        = bool
  default     = false
}
