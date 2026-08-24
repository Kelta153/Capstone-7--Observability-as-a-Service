variable "project_name" {
  type    = string
  default = "observability-capstone"
}

variable "ec2_web_access_log_group_name" {
  description = "EC2 Nginx access log group"
  type        = string
}

variable "ec2_web_error_log_group_name" {
  description = "EC2 Nginx error log group"
  type        = string
}

variable "ecs_app_log_group_name" {
  description = "ECS app + xray log group"
  type        = string
}

variable "rds_log_group_names" {
  description = "RDS CloudWatch log group names (error, general, slowquery)"
  type        = list(string)
}