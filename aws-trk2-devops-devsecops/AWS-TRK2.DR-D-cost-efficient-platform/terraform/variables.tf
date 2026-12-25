variable "services" {
  description = "The golden path. One entry per service: who owns it, where it runs, and what it may cost."
  type = map(object({
    team           = string
    environment    = string
    runtime        = string
    monthly_budget = number
    memory         = optional(number, 512)
    arch           = optional(string, "arm64")
  }))
  default = {
    letters = { team = "claims", environment = "prod", runtime = "lambda", monthly_budget = 20 }
    scanner = { team = "documents", environment = "dev", runtime = "fargate", monthly_budget = 15 }
  }
  validation {
    condition     = alltrue([for s in values(var.services) : contains(["claims", "documents", "platform"], s.team)])
    error_message = "Every service needs an owner: team must be claims, documents or platform."
  }
  validation {
    condition     = alltrue([for s in values(var.services) : s.monthly_budget > 0])
    error_message = "Every service needs a monthly_budget above 0. Who pays, and how much?"
  }
  validation {
    condition     = alltrue([for s in values(var.services) : contains(["lambda", "fargate"], s.runtime)])
    error_message = "The golden path has two runtimes: lambda and fargate. For anything else, write an ADR first."
  }
  validation {
    condition     = alltrue([for s in values(var.services) : contains(["dev", "test", "prod"], s.environment)])
    error_message = "environment must be dev, test or prod."
  }
}

variable "monthly_budget" {
  description = "What the CFO signed for the whole platform, in dollars. Small on purpose, so that a real alert arrives."
  type        = number
  default     = 5
}

variable "enable_account_settings" {
  description = "Switches on things for the whole account: Compute Optimizer, Cost Optimization Hub and cost allocation tags. No charge. Destroy switches them off again."
  type        = bool
  default     = false
}

variable "active_tags" {
  description = "Tag keys to use in billing reports. AWS must have seen a key on a resource first, which can take a day."
  type        = set(string)
  default     = []
}
