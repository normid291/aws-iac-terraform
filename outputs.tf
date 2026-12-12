output "vpc_id" {
  description = "Created VPC"
  value       = module.vpc.vpc_id
}

output "public_subnet_ids" {
  description = "Public subnets, one per AZ"
  value       = module.vpc.public_subnet_ids
}

output "private_subnet_ids" {
  description = "Private subnets holding the database"
  value       = module.vpc.private_subnet_ids
}

output "web_security_group_id" {
  description = "Security group attached to the web server"
  value       = module.vpc.web_sg_id
}

output "web_instance_id" {
  description = "Web server instance"
  value       = module.ec2.web_instance_id
}

output "web_public_ip" {
  description = "Public address of the web server"
  value       = module.ec2.web_public_ip
}

output "web_url" {
  description = "URL the web server should answer on"
  value       = "http://${module.ec2.web_public_ip}/"
}

output "db_instance_endpoint" {
  description = "Database endpoint, private and reachable only from the web security group"
  value       = module.rds.db_instance_endpoint
  sensitive   = true
}

output "db_instance_arn" {
  description = "ARN of the database, for attaching IAM policies later"
  value       = module.rds.db_instance_arn
}
