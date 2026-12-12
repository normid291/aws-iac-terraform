variable "project_name" {
  description = "Prefix for resource names"
  type        = string
}

variable "vpc_cidr" {
  description = "CIDR block for the VPC"
  type        = string
}

variable "availability_zones" {
  description = "AZs to spread the subnets across"
  type        = list(string)
}

variable "public_subnet_cidrs" {
  description = "One public CIDR per AZ"
  type        = list(string)
}

variable "private_subnet_cidrs" {
  description = "One private CIDR per AZ"
  type        = list(string)
}
