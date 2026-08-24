variable "vpc_id" {
  description = "VPC ID where security groups will be created"
  type        = string
}

variable "project_name" {
  description = "Used for resource naming/tags"
  type        = string
  default     = "observability-capstone"
}