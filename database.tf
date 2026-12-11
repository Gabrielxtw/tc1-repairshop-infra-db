data "aws_caller_identity" "current" {}

# Network and cluster security group created by tc1-repairshop-infra-k8s, which must be
# applied first.
data "terraform_remote_state" "k8s" {
  backend = "s3"

  config = {
    bucket = "tc1-repairshop-tfstate-${data.aws_caller_identity.current.account_id}"
    key    = "tc1-repairshop/k8s.tfstate"
    region = var.aws_region
  }
}

locals {
  k8s = data.terraform_remote_state.k8s.outputs
}

# Latest SQL Server 2022 Express version the Region offers.
data "aws_rds_engine_version" "sqlserver" {
  engine  = "sqlserver-ex"
  version = var.db_engine_version
  latest  = true
}

# Fails at plan time, instead of during the apply, if the Region does not offer this engine
# version, instance class and storage type together. Also tells whether encryption is supported.
data "aws_rds_orderable_db_instance" "sqlserver" {
  engine                     = data.aws_rds_engine_version.sqlserver.engine
  engine_version             = data.aws_rds_engine_version.sqlserver.version_actual
  license_model              = "license-included"
  storage_type               = "gp3"
  preferred_instance_classes = [var.db_instance_class]
}

# Alphanumeric: satisfies the SQL Server password policy and never needs escaping in the
# connection string.
resource "random_password" "db" {
  length      = 32
  special     = false
  min_upper   = 2
  min_lower   = 2
  min_numeric = 2
}

resource "aws_db_subnet_group" "this" {
  name        = var.name
  description = "Subnets of the ${var.name} VPC, one per Availability Zone"
  subnet_ids  = local.k8s.public_subnet_ids
}

resource "aws_security_group" "db" {
  name        = "${var.name}-sqlserver"
  description = "RDS SQL Server, reachable only from the EKS cluster and the db-clients group"
  vpc_id      = local.k8s.vpc_id

  tags = {
    Name = "${var.name}-sqlserver"
  }
}

# For clients outside the cluster that need the database, such as the auth Lambda.
resource "aws_security_group" "db_clients" {
  name        = "${var.name}-db-clients"
  description = "Grants access to the RDS SQL Server; attach it to the auth Lambda"
  vpc_id      = local.k8s.vpc_id

  tags = {
    Name = "${var.name}-db-clients"
  }
}

# Separate rule resources, because the two groups reference each other.
resource "aws_vpc_security_group_ingress_rule" "db_from_cluster" {
  security_group_id            = aws_security_group.db.id
  description                  = "SQL Server from EKS nodes and pods"
  ip_protocol                  = "tcp"
  from_port                    = 1433
  to_port                      = 1433
  referenced_security_group_id = local.k8s.cluster_security_group_id
}

resource "aws_vpc_security_group_ingress_rule" "db_from_clients" {
  security_group_id            = aws_security_group.db.id
  description                  = "SQL Server from the db-clients group"
  ip_protocol                  = "tcp"
  from_port                    = 1433
  to_port                      = 1433
  referenced_security_group_id = aws_security_group.db_clients.id
}

resource "aws_vpc_security_group_egress_rule" "clients_to_db" {
  security_group_id            = aws_security_group.db_clients.id
  description                  = "SQL Server on the database"
  ip_protocol                  = "tcp"
  from_port                    = 1433
  to_port                      = 1433
  referenced_security_group_id = aws_security_group.db.id
}

resource "aws_db_instance" "this" {
  identifier     = var.name
  engine         = data.aws_rds_orderable_db_instance.sqlserver.engine
  engine_version = data.aws_rds_orderable_db_instance.sqlserver.engine_version
  license_model  = data.aws_rds_orderable_db_instance.sqlserver.license_model
  instance_class = data.aws_rds_orderable_db_instance.sqlserver.instance_class

  allocated_storage = var.db_allocated_storage
  storage_type      = data.aws_rds_orderable_db_instance.sqlserver.storage_type
  # Encrypted with the AWS managed key whenever this edition and instance class support it.
  storage_encrypted = data.aws_rds_orderable_db_instance.sqlserver.supports_storage_encryption

  # RDS for SQL Server takes no database name: the API creates one database per environment
  # on startup (EF Core migrations).
  username = var.db_username
  password = random_password.db.result
  port     = 1433

  db_subnet_group_name   = aws_db_subnet_group.this.name
  vpc_security_group_ids = [aws_security_group.db.id]
  publicly_accessible    = false
  # Express Edition does not support Multi-AZ.
  multi_az = false

  backup_retention_period = 1
  skip_final_snapshot     = true
  deletion_protection     = false
  apply_immediately       = true

  lifecycle {
    # RDS applies minor version upgrades by itself (auto_minor_version_upgrade); keep them.
    ignore_changes = [engine_version]
  }
}
