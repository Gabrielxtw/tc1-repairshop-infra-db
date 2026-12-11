locals {
  # One database per environment on the same instance, in the format the API reads
  # (ConnectionStrings__DefaultConnection).
  connection_strings = {
    for env in var.environments : env => join(";", [
      "Server=${aws_db_instance.this.address},${aws_db_instance.this.port}",
      "Database=${var.db_name_prefix}_${env}",
      "User Id=${aws_db_instance.this.username}",
      "Password=${random_password.db.result}",
      "TrustServerCertificate=True",
    ])
  }
}

# The API pipeline and the auth Lambda read their connection string from here at deploy time,
# so they do not depend on this Terraform state.
resource "aws_ssm_parameter" "connection_string" {
  for_each = toset(var.environments)

  name        = "/${var.name}/${each.key}/db/connection-string"
  description = "Database connection string of the ${each.key} environment"
  type        = "SecureString"
  value       = local.connection_strings[each.key]
}
