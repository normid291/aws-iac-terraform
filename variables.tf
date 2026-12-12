variable "region" {
  description = "AWS region for every resource in this project"
  type        = string
  default     = "eu-west-2"
}

variable "environment" {
  description = "Environment name, used in tags and the resource prefix"
  type        = string
  default     = "demo"
}

variable "project_name" {
  description = "Prefix for every resource name, so a teardown is deterministic"
  type        = string
  default     = "aws-iac-terraform"
}

variable "vpc_cidr" {
  description = "CIDR block for the VPC"
  type        = string
  default     = "10.0.0.0/16"
}

variable "availability_zones" {
  description = "Two AZs, one per subnet pair"
  type        = list(string)
  default     = ["eu-west-2a", "eu-west-2b"]
}

variable "public_subnet_cidrs" {
  description = "Public subnet CIDR blocks, one per AZ"
  type        = list(string)
  default     = ["10.0.1.0/24", "10.0.2.0/24"]

  validation {
    condition     = length(var.public_subnet_cidrs) == length(var.availability_zones)
    error_message = "There must be exactly one public subnet CIDR per availability zone."
  }
}

variable "private_subnet_cidrs" {
  description = "Private subnet CIDR blocks, one per AZ"
  type        = list(string)
  default     = ["10.0.11.0/24", "10.0.12.0/24"]

  validation {
    condition     = length(var.private_subnet_cidrs) == length(var.availability_zones)
    error_message = "There must be exactly one private subnet CIDR per availability zone."
  }
}

variable "instance_type" {
  description = "EC2 instance type for the web server"
  type        = string
  default     = "t3.micro"
}

variable "db_instance_type" {
  description = "RDS instance type"
  type        = string
  default     = "db.t3.micro"
}

variable "db_multi_az" {
  description = "Run a standby in the second AZ. Doubles the cost, so off for a demo."
  type        = bool
  default     = false
}

variable "db_backup_retention_days" {
  description = "Automated backup retention, 0 disables backups"
  type        = number
  default     = 1

  validation {
    condition     = var.db_backup_retention_days == 0 || (var.db_backup_retention_days >= 1 && var.db_backup_retention_days <= 35)
    error_message = "Backup retention must be 0 (off) or between 1 and 35 days."
  }
}

# The original hardcodes deletion_protection = true. Terraform cannot turn that
# off as part of a destroy, so `terraform destroy` fails with
# InvalidParameterCombination and the database bills forever. Making it a
# variable means cleanup.sh can lower it first, and a real environment can keep
# it on.
variable "db_deletion_protection" {
  description = "Block deletion of the database. cleanup.sh lowers this before destroying."
  type        = bool
  default     = true
}

variable "db_skip_final_snapshot" {
  description = "Skip the final snapshot on destroy. A fixed snapshot identifier collides on the second destroy, so this is explicit."
  type        = bool
  default     = true
}

variable "db_username" {
  description = "Database master username"
  type        = string
  default     = "dbadmin"

  validation {
    condition     = can(regex("^[a-zA-Z][a-zA-Z0-9_]{0,15}$", var.db_username))
    error_message = "Postgres master usernames must start with a letter and contain only letters, digits and underscores."
  }
}

variable "db_password" {
  description = "Database master password, supplied through TF_VAR_db_password or a tfvars file that is not committed"
  type        = string
  sensitive   = true

  validation {
    condition     = length(var.db_password) >= 16
    error_message = "Use at least 16 characters. The password ends up in state either way, so length is the cheap win."
  }
}
