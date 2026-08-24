variable "vpc_id" {
  type = string
}

variable "internal" {
  description = "Whether this ALB is internal (private) or internet-facing"
  type        = bool
  default     = false
}

variable "subnet_ids" {
  description = "Subnets for this ALB (public subnets for internet-facing, private for internal)"
  type        = list(string)
}

variable "target_port" {
  description = "Port the target group forwards to"
  type        = number
  default     = 8080
}

variable "alb_name_suffix" {
  description = "Suffix to distinguish multiple ALBs, e.g. 'public' or 'internal'"
  type        = string
  default     = "alb"
}

variable "alb_sg_id" {
  type = string
}
variable "project_name" {
  type    = string
  default = "observability-capstone"
}