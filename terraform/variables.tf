variable "project" { 
  type    = string
  default = "finops-lite"
}

variable "region" { 
  type    = string
  default = "eu-west-1"
}

variable "account_id" { 
  type = string
}

# Schedules
variable "daily_cron" { 
  type    = string
  default = "cron(0 6 * * ? *)"  # daily 06:00 UTC
}

variable "poller_cron" { 
  type    = string
  default = "cron(0/15 * * * ? *)"  # every 15 min
}

# Optional ALB target group ARN for reliability metrics
variable "alb_target_group_arn" {
  type        = string
  description = "ALB Target Group ARN for latency and 5xx. Leave blank to skip."
  default     = ""
}

# SLO settings
variable "slo_availability_target" { 
  type    = number
  default = 0.999
}

variable "latency_objective_ms" { 
  type    = number
  default = 800
}

variable "slo_window_days" { 
  type    = number
  default = 28
}

# Budgets
variable "budget_total_usd" { 
  type    = number
  default = 5
}

variable "budget_ec2other_usd" { 
  type    = number
  default = 2
}

variable "budget_email" { 
  type        = string
  default     = ""
  description = "Email for budget alerts. Leave blank to skip."
}

# Per-environment config (JSON string). Example:
# {"environments":[
#   {"name":"prod","ce_tag_key":"Environment","ce_tag_value":"prod","log_prefix":"/aws/ecs/prod","ebs_tag_key":"Environment","ebs_tag_value":"prod"},
#   {"name":"dev","ce_tag_key":"Environment","ce_tag_value":"dev","log_prefix":"/aws/ecs/dev","ebs_tag_key":"Environment","ebs_tag_value":"dev"}
# ]}
variable "env_config_json" {
  type        = string
  default     = ""
  description = "JSON string describing environments for per-env breakdown. Leave blank to disable."
}

# SNS anomaly email (optional)
variable "sns_email" {
  type        = string
  default     = ""
  description = "Email for SNS anomaly alerts. Leave blank to skip subscription."
}
