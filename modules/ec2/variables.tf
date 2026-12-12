variable "project_name" {
  description = "Prefix for resource names"
  type        = string
}

variable "subnet_id" {
  description = "Public subnet for the web server"
  type        = string
}

variable "security_group_id" {
  description = "Web security group"
  type        = string
}

variable "instance_type" {
  description = "Instance size"
  type        = string
}
