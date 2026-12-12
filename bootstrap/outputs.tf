output "bucket" {
  description = "Name of the state bucket"
  value       = aws_s3_bucket.state.id
}

output "dynamodb_table" {
  description = "Name of the lock table"
  value       = aws_dynamodb_table.lock.name
}

output "region" {
  description = "Region both live in"
  value       = var.region
}
