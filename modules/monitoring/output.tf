output "sns_topic_arn" {
  value = aws_sns_topic.alerts.arn
}

output "lambda_function_name" {
  value = aws_lambda_function.remediation.function_name
}

output "dashboard_name" {
  value = aws_cloudwatch_dashboard.main.dashboard_name
}