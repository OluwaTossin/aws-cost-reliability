output "data_bucket" { 
  value = aws_s3_bucket.data.bucket
}

output "site_url" { 
  value = "http://${aws_s3_bucket.site.bucket}.s3-website-${var.region}.amazonaws.com"
}

output "dashboard" { 
  value = "https://${var.region}.console.aws.amazon.com/cloudwatch/home?region=${var.region}#dashboards:name=${var.project}-kpis"
}

output "collector_fn" { 
  value = aws_lambda_function.collector.function_name
}

output "poller_fn" { 
  value = aws_lambda_function.poller.function_name
}

output "sns_topic_arn" {
  value = aws_sns_topic.anomalies.arn
}
