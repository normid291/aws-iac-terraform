terraform {
  required_version = ">= 1.6.0"

  required_providers {
    random = {
      source  = "hashicorp/random"
      version = "~> 3.0"
    }
  }
}

# A timestamp in the snapshot name makes every plan a diff. A random suffix is
# generated once, stored in state, and therefore stable across applies while
# still not colliding with the snapshot from a previous destroy.
resource "random_id" "final_snapshot" {
  byte_length = 4
}

resource "aws_db_subnet_group" "rds" {
  name       = "${var.project_name}-db-subnet-group"
  subnet_ids = var.subnet_ids

  tags = {
    Name = "${var.project_name}-db-subnet-group"
  }
}

resource "aws_db_instance" "main" {
  identifier = "${var.project_name}-db"
  engine     = "postgres"

  # Major version only, so a fresh minor release does not swap the engine out
  # from under an existing database.
  engine_version         = "15"
  instance_class         = var.instance_type
  allocated_storage      = 20
  storage_type           = "gp3"
  storage_encrypted      = true
  db_name                = "appdb"
  username               = var.db_username
  password               = var.db_password
  db_subnet_group_name   = aws_db_subnet_group.rds.name
  vpc_security_group_ids = [var.db_security_group_id]

  # Private subnet, no public address, no route to the internet. Reachable only
  # from the web security group on 5432.
  publicly_accessible = false
  multi_az            = var.multi_az

  backup_retention_period = var.backup_retention
  apply_immediately       = true

  # A fixed final snapshot identifier fails on the second destroy, after the
  # first snapshot already exists. The suffix is generated once and kept in
  # state, so it stays stable between applies and unique between rebuilds.
  skip_final_snapshot       = var.skip_final_snapshot
  deletion_protection       = var.deletion_protection
  final_snapshot_identifier = var.skip_final_snapshot ? null : "${var.project_name}-final-${random_id.final_snapshot.hex}"

  tags = {
    Name = "${var.project_name}-db"
  }
}
