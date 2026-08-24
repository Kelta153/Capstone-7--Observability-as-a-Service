output "asg_name" {
  value = aws_autoscaling_group.web.name
}

output "web_role_name" {
  value = aws_iam_role.web.name
}

output "web_access_log_group_name" {
  value = aws_cloudwatch_log_group.web_access.name
}

output "web_error_log_group_name" {
  value = aws_cloudwatch_log_group.web_error.name
}