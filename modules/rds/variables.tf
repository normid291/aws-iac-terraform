variable "project_name" {
  description = "Prefix for resource names"
  type        = string
}

variable "subnet_ids" {
  description = "Private subnets, must span at least two AZs"
  type        = list(string)
}

variable "db_username" {
  description = "Master username"
  type        = string
}

variable "db_password" {
  description = "Master password"
  type        = string
  sensitive   = true
}

variable "instance_type" {
  description = "RDS instance class"
  type        = string
}

variable "db_security_group_id" {
  description = "Security group allowing 5432 from the web tier"
  type        = string
}

variable "multi_az" {
  description = "Run a standby in the second AZ"
  type        = bool
}

variable "backup_retention" {
  description = "Automated backup retention in days"
  type        = number
}

variable "deletion_protection" {
  description = "Block deletion of the database"
  type        = bool
}

variable "skip_final_snapshot" {
  description = "Skip the final snapshot on destroy"
  type        = bool
}
