variable "vpc_id" {
  type = string
}

variable "public_subnet_ids" {
  description = "Subnets for the ASG (EC2 instances live in public subnets so ALB can reach them; adjust if you want them private)"
  type        = list(string)
}

variable "web_sg_id" {
  type = string
}

variable "target_group_arn" {
  description = "Public ALB's target group ARN to register instances with"
  type        = string
}

variable "internal_alb_dns_name" {
  description = "DNS name of the internal ALB, which Nginx proxies to"
  type        = string
}

variable "instance_type" {
  type    = string
  default = "t3.micro"
}

variable "project_name" {
  type    = string
  default = "observability-capstone"
}