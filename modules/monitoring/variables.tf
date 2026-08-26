variable "project_name" {
  type    = string
  default = "observability-capstone"
}

variable "ecs_cluster_name" {
  type = string
}

variable "ecs_service_name" {
  type = string
}

variable "alb_arn_suffix" {
  description = "ARN suffix of the public ALB, needed for its CloudWatch metric dimension"
  type        = string
}

variable "target_group_arn_suffix" {
  description = "ARN suffix of the public ALB target group"
  type        = string
}

variable "ecs_log_group_name" {
  type = string
}

variable "notification_email" {
  description = "Email to receive SNS alerts"
  type        = string
}