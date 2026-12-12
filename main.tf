provider "aws" {
  region = var.region

  # Every resource inherits these, so nothing is created untagged and
  # `terraform destroy` is not the only way to find what belongs to this stack.
  default_tags {
    tags = {
      Project     = var.project_name
      ManagedBy   = "opencode"
      Environment = var.environment
      Tool        = "terraform"
    }
  }
}

module "vpc" {
  source = "./modules/vpc"

  project_name         = var.project_name
  vpc_cidr             = var.vpc_cidr
  availability_zones   = var.availability_zones
  public_subnet_cidrs  = var.public_subnet_cidrs
  private_subnet_cidrs = var.private_subnet_cidrs
}

module "ec2" {
  source = "./modules/ec2"

  project_name      = var.project_name
  subnet_id         = module.vpc.public_subnet_ids[0]
  security_group_id = module.vpc.web_sg_id
  instance_type     = var.instance_type
}

module "rds" {
  source = "./modules/rds"

  project_name         = var.project_name
  subnet_ids           = module.vpc.private_subnet_ids
  db_username          = var.db_username
  db_password          = var.db_password
  instance_type        = var.db_instance_type
  db_security_group_id = module.vpc.db_sg_id
  multi_az             = var.db_multi_az
  backup_retention     = var.db_backup_retention_days
  deletion_protection  = var.db_deletion_protection
  skip_final_snapshot  = var.db_skip_final_snapshot
}
