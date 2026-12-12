variable "region" {
  description = "Region for the state bucket and lock table"
  type        = string
  default     = "eu-west-2"
}

variable "project_name" {
  description = "Prefix for every resource name"
  type        = string
  default     = "aws-iac-terraform"
}
