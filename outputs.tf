output "db_endpoint" {
  description = "RDS hostname; private, reachable only from inside the VPC."
  value       = aws_db_instance.this.address
}

output "db_port" {
  description = "SQL Server port."
  value       = aws_db_instance.this.port
}

output "db_engine_version" {
  description = "SQL Server version running on the instance."
  value       = aws_db_instance.this.engine_version_actual
}

output "db_security_group_id" {
  description = "Security group of the database."
  value       = aws_security_group.db.id
}

output "db_client_security_group_id" {
  description = "Security group to attach to the auth Lambda (or any client outside the cluster) to reach the database."
  value       = aws_security_group.db_clients.id
}

output "connection_string_parameters" {
  description = "SSM parameter (SecureString) holding each environment's connection string."
  value       = { for env, parameter in aws_ssm_parameter.connection_string : env => parameter.name }
}

output "connection_strings" {
  description = "Connection string per environment. Read with: terraform output -json connection_strings"
  value       = local.connection_strings
  sensitive   = true
}
