output "bucket_name" {
  value = aws_s3_bucket.logs.id
}

output "firehose_stream_name" {
  value = aws_kinesis_firehose_delivery_stream.logs.name
}