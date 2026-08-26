provider "aws" {
  region = var.aws_region

  default_tags {
    tags = {
      Project     = "aws-observability-capstone"
      Environment = "dev"
      ManagedBy   = "terraform"
    }
  }
}

module "vpc" {
  source = "../../modules/vpc"

  project_name = "observability-capstone"
}

module "security_groups" {
  source = "../../modules/security-groups"

  vpc_id       = module.vpc.vpc_id
  project_name = "observability-capstone"
}

module "rds" {
  source = "../../modules/rds"

  vpc_id             = module.vpc.vpc_id
  private_subnet_ids = module.vpc.private_subnet_ids
  rds_sg_id          = module.security_groups.rds_sg_id
  project_name       = "observability-capstone"
  db_password        = var.db_password
}

module "ecr" {
  source = "../../modules/ecr"

  project_name = "observability-capstone"
}

# Public-facing ALB - internet → EC2 web tier
module "alb_public" {
  source = "../../modules/alb"

  vpc_id          = module.vpc.vpc_id
  subnet_ids      = module.vpc.public_subnet_ids
  alb_sg_id       = module.security_groups.alb_sg_id
  internal        = false
  target_port     = 80
  alb_name_suffix = "pub"
  project_name    = "observability-capstone"
}

# Internal ALB - EC2 web tier → ECS Fargate app tier
module "alb_internal" {
  source = "../../modules/alb"

  vpc_id          = module.vpc.vpc_id
  subnet_ids      = module.vpc.private_subnet_ids
  alb_sg_id       = module.security_groups.internal_alb_sg_id
  internal        = true
  target_port     = 8080
  alb_name_suffix = "int"
  project_name    = "observability-capstone"
}

module "ecs" {
  source = "../../modules/ecs"

  vpc_id              = module.vpc.vpc_id
  private_subnet_ids  = module.vpc.private_subnet_ids
  ecs_sg_id           = module.security_groups.ecs_sg_id
  target_group_arn    = module.alb_internal.target_group_arn
  ecr_image_url       = "${module.ecr.repository_url}:latest"
  db_endpoint         = module.rds.db_endpoint
  db_password         = var.db_password
  project_name        = "observability-capstone"
  aws_region          = var.aws_region
}

module "ec2_web" {
  source = "../../modules/ec2-web"

  vpc_id                = module.vpc.vpc_id
  public_subnet_ids     = module.vpc.public_subnet_ids
  web_sg_id             = module.security_groups.web_sg_id
  target_group_arn      = module.alb_public.target_group_arn
  internal_alb_dns_name = module.alb_internal.alb_dns_name
  project_name          = "observability-capstone"
}

module "log_pipeline" {
  source = "../../modules/log-pipeline"

  project_name                   = "observability-capstone"
  ec2_web_access_log_group_name  = module.ec2_web.web_access_log_group_name
  ec2_web_error_log_group_name   = module.ec2_web.web_error_log_group_name
  ecs_app_log_group_name         = module.ecs.log_group_name
  rds_log_group_names = [
    "/aws/rds/instance/observability-capstone-db/error",
    "/aws/rds/instance/observability-capstone-db/general",
    "/aws/rds/instance/observability-capstone-db/slowquery",
  ]
}

module "monitoring" {
  source = "../../modules/monitoring"

  project_name        = "observability-capstone"
  ecs_cluster_name     = module.ecs.cluster_name
  ecs_service_name     = "observability-capstone-service"
  alb_arn_suffix       = module.alb_public.alb_arn_suffix
  target_group_arn_suffix = module.alb_public.target_group_arn_suffix
  ecs_log_group_name   = module.ecs.log_group_name
  notification_email   = var.notification_email
}