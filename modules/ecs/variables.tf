variable "vpc_id" {
  type = string
}

variable "private_subnet_ids" {
  type = list(string)
}

variable "ecs_sg_id" {
  type = string
}

variable "target_group_arn" {
  type = string
}

variable "ecr_image_url" {
  description = "Full image URI, e.g. <repo_url>:latest"
  type        = string
}

variable "db_endpoint" {
  description = "RDS endpoint (host:port)"
  type        = string
}

variable "db_name" {
  type    = string
  default = "appdb"
}

variable "db_username" {
  type    = string
  default = "admin"
}

variable "db_password" {
  type      = string
  sensitive = true
}

variable "project_name" {
  type    = string
  default = "observability-capstone"
}

variable "aws_region" {
  type    = string
  default = "us-east-1"
}