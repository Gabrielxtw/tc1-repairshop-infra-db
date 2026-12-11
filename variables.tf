variable "aws_region" {
  description = "AWS Region, the same as tc1-repairshop-infra-k8s. AWS Academy Learner Lab only allows us-east-1 and us-west-2."
  type        = string
  default     = "us-east-1"

  validation {
    condition     = contains(["us-east-1", "us-west-2"], var.aws_region)
    error_message = "AWS Academy Learner Lab only allows the us-east-1 and us-west-2 Regions."
  }
}

variable "name" {
  description = "Project name: prefix of the resource names and of the SSM parameters."
  type        = string
  default     = "tc1-repairshop"
}

variable "environments" {
  description = "Environments (Kubernetes namespaces). Each one gets its own database on the instance and its own connection string."
  type        = list(string)
  default     = ["homolog", "prod"]
}

variable "db_engine_version" {
  description = "SQL Server major version (16.00 = SQL Server 2022). The latest minor version the Region offers is used."
  type        = string
  default     = "16.00"
}

variable "db_instance_class" {
  description = "RDS instance class. Learner Lab only allows small sizes; db.t3.small (2 GiB) leaves SQL Server room to run."
  type        = string
  default     = "db.t3.small"
}

variable "db_allocated_storage" {
  description = "Storage in GiB. 20 is the minimum for SQL Server; Express Edition also limits each database to 10 GB."
  type        = number
  default     = 20

  validation {
    condition     = var.db_allocated_storage >= 20
    error_message = "RDS for SQL Server needs at least 20 GiB of storage."
  }
}

variable "db_username" {
  description = "Master user of the instance, used by the API. SQL Server reserves 'sa'."
  type        = string
  default     = "tcadmin"

  validation {
    condition     = can(regex("^[A-Za-z][A-Za-z0-9_]{0,127}$", var.db_username)) && lower(var.db_username) != "sa"
    error_message = "Use 1 to 128 letters, digits or underscores, starting with a letter, and not 'sa'."
  }
}

variable "db_name_prefix" {
  description = "Database name prefix. The API creates <prefix>_<environment> on startup (EF Core migrations)."
  type        = string
  default     = "TC1RepairShop"
}
