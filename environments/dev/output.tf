output "vpc_id" {
  value = module.vpc.vpc_id
}

output "public_subnet_ids" {
  value = module.vpc.public_subnet_ids
}

output "private_subnet_ids" {
  value = module.vpc.private_subnet_ids
}

output "alb_sg_id" {
  value = module.security_groups.alb_sg_id
}

output "web_sg_id" {
  value = module.security_groups.web_sg_id
}

output "ecs_sg_id" {
  value = module.security_groups.ecs_sg_id
}

output "rds_sg_id" {
  value = module.security_groups.rds_sg_id
}

output "db_endpoint" {
  value = module.rds.db_endpoint
}

output "ecr_repository_url" {
  value = module.ecr.repository_url
}

output "public_alb_dns_name" {
  value = module.alb_public.alb_dns_name
}

output "internal_alb_dns_name" {
  value = module.alb_internal.alb_dns_name
}

output "ecs_cluster_name" {
  value = module.ecs.cluster_name
}

output "logs_bucket_name" {
  value = module.log_pipeline.bucket_name
}

output "firehose_stream_name" {
  value = module.log_pipeline.firehose_stream_name
}

output "dashboard_url" {
  value = "https://us-east-1.console.aws.amazon.com/cloudwatch/home?region=us-east-1#dashboards:name=${module.monitoring.dashboard_name}"
}