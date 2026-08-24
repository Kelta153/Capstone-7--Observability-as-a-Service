output "asg_name" {
  value = aws_autoscaling_group.web.name
}

output "web_role_name" {
  value = aws_iam_role.web.name
}