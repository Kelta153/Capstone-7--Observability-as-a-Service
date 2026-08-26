# Destination bucket for all archived logs
resource "aws_s3_bucket" "logs" {
  bucket = "${var.project_name}-logs-${data.aws_caller_identity.current.account_id}"
  force_destroy = true # allow auto-deletion of all objects when destroying the bucket
  tags = {
    Name = "${var.project_name}-logs"
  }
}

data "aws_caller_identity" "current" {}

resource "aws_s3_bucket_lifecycle_configuration" "logs" {
  bucket = aws_s3_bucket.logs.id

  rule {
    id     = "expire-old-logs"
    status = "Enabled"

    filter{}

    expiration {
      days = 90 # keep 90 days, then auto-delete - reasonable for a capstone, avoids unbounded storage cost
    }
  }
}

# IAM role Firehose assumes to write into S3
resource "aws_iam_role" "firehose" {
  name = "${var.project_name}-firehose-role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Action    = "sts:AssumeRole"
      Effect    = "Allow"
      Principal = { Service = "firehose.amazonaws.com" }
    }]
  })
}

resource "aws_iam_role_policy" "firehose_s3" {
  name = "${var.project_name}-firehose-s3-policy"
  role = aws_iam_role.firehose.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect = "Allow"
      Action = [
        "s3:AbortMultipartUpload",
        "s3:GetBucketLocation",
        "s3:GetObject",
        "s3:ListBucket",
        "s3:ListBucketMultipartUploads",
        "s3:PutObject"
      ]
      Resource = [
        aws_s3_bucket.logs.arn,
        "${aws_s3_bucket.logs.arn}/*"
      ]
    }]
  })
}

# CloudWatch Logs group for Firehose's own error/delivery logs (useful for debugging the pipeline itself)
resource "aws_cloudwatch_log_group" "firehose" {
  name              = "/firehose/${var.project_name}"
  retention_in_days = 14
}

resource "aws_cloudwatch_log_stream" "firehose" {
  name           = "s3-delivery"
  log_group_name = aws_cloudwatch_log_group.firehose.name
}

# The Firehose delivery stream itself - shared across all log sources
resource "aws_kinesis_firehose_delivery_stream" "logs" {
  name        = "${var.project_name}-log-stream"
  destination = "extended_s3"

  extended_s3_configuration {
    role_arn   = aws_iam_role.firehose.arn
    bucket_arn = aws_s3_bucket.logs.arn

    # Records go into S3 partitioned by source-prefix (set per subscription filter below) and date
    prefix              = "raw/"
    error_output_prefix = "errors/"

    buffering_size     = 5   # MB - flush to S3 when buffer hits 5MB...
    buffering_interval = 300 # ...or every 5 minutes, whichever comes first

    cloudwatch_logging_options {
      enabled         = true
      log_group_name  = aws_cloudwatch_log_group.firehose.name
      log_stream_name = aws_cloudwatch_log_stream.firehose.name
    }
  }

  tags = {
    Name = "${var.project_name}-log-stream"
  }
}

# IAM role CloudWatch Logs assumes to push into Firehose
resource "aws_iam_role" "cwl_to_firehose" {
  name = "${var.project_name}-cwl-to-firehose-role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Action    = "sts:AssumeRole"
      Effect    = "Allow"
      Principal = { Service = "logs.amazonaws.com" }
    }]
  })
}

resource "aws_iam_role_policy" "cwl_to_firehose" {
  name = "${var.project_name}-cwl-to-firehose-policy"
  role = aws_iam_role.cwl_to_firehose.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect   = "Allow"
      Action   = ["firehose:PutRecord", "firehose:PutRecordBatch"]
      Resource = aws_kinesis_firehose_delivery_stream.logs.arn
    }]
  })
}

# Subscription filters - one per log group, each wires that group into the shared Firehose stream
resource "aws_cloudwatch_log_subscription_filter" "ec2_access" {
  name            = "${var.project_name}-ec2-access-to-firehose"
  log_group_name  = var.ec2_web_access_log_group_name
  filter_pattern  = ""
  destination_arn = aws_kinesis_firehose_delivery_stream.logs.arn
  role_arn        = aws_iam_role.cwl_to_firehose.arn
}

resource "aws_cloudwatch_log_subscription_filter" "ec2_error" {
  name            = "${var.project_name}-ec2-error-to-firehose"
  log_group_name  = var.ec2_web_error_log_group_name
  filter_pattern  = ""
  destination_arn = aws_kinesis_firehose_delivery_stream.logs.arn
  role_arn        = aws_iam_role.cwl_to_firehose.arn
}

resource "aws_cloudwatch_log_subscription_filter" "ecs_app" {
  name            = "${var.project_name}-ecs-app-to-firehose"
  log_group_name  = var.ecs_app_log_group_name
  filter_pattern  = ""
  destination_arn = aws_kinesis_firehose_delivery_stream.logs.arn
  role_arn        = aws_iam_role.cwl_to_firehose.arn
}

resource "aws_cloudwatch_log_subscription_filter" "rds" {
  count           = length(var.rds_log_group_names)
  name            = "${var.project_name}-rds-${count.index}-to-firehose"
  log_group_name  = var.rds_log_group_names[count.index]
  filter_pattern  = ""
  destination_arn = aws_kinesis_firehose_delivery_stream.logs.arn
  role_arn        = aws_iam_role.cwl_to_firehose.arn
}