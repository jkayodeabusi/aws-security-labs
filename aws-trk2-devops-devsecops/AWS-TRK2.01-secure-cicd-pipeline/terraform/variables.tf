variable "region" {
  description = "Region for every resource in both accounts"
  type        = string
  default     = "us-east-1"
}

variable "tooling_account_id" {
  description = "Account that holds the pipeline, the build and the artifacts. Use a dedicated tooling account; the recorded run used the Organization's management account because the member account's CodeBuild quota was 0"
  type        = string
}

variable "prod_account_id" {
  description = "Production account: the pipeline can only deploy here through one narrow role"
  type        = string
}

variable "tooling_assume_role" {
  description = "Assume admin_role_name into the tooling account (false if your credentials are already in it)"
  type        = bool
  default     = true
}

variable "admin_role_name" {
  description = "Role Terraform assumes in each member account"
  type        = string
  default     = "OrganizationAccountAccessRole"
}

variable "github_repo" {
  description = "Your fork of the labs repository, as owner/name (the pipeline builds this lab's app/ folder from it)"
  type        = string
}

variable "branch" {
  description = "Branch the pipeline watches (a demo branch keeps test commits off main)"
  type        = string
  default     = "trk201-pipeline-demo"
}

variable "name" {
  description = "Name prefix for every resource"
  type        = string
  default     = "halcyon-trk201"
}

variable "instance_type" {
  description = "Size of the staging and production servers (one each). t3.nano (0.5 GB) ran out of memory installing the CodeDeploy agent"
  type        = string
  default     = "t3.micro"
}

variable "enable_build_explainer" {
  description = "When a build fails, a Lambda summarises the log with code and asks a Bedrock model to explain it"
  type        = bool
  default     = true
}

variable "explainer_model_id" {
  description = "Bedrock model (or inference profile) for the build explainer"
  type        = string
  default     = "us.amazon.nova-lite-v1:0"
}

variable "app_path" {
  description = "Folder of the app inside the repository; only pushes that change it start the pipeline"
  type        = string
  default     = "aws-trk2-devops-devsecops/AWS-TRK2.01-secure-cicd-pipeline/app"
}
