output "db_instance_endpoint" {
  value     = aws_db_instance.main.endpoint
  sensitive = true
}

output "db_instance_arn" {
  value = aws_db_instance.main.arn
}

output "db_instance_id" {
  value = aws_db_instance.main.identifier
}
