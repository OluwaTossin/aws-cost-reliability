terraform {
  required_version = ">= 1.6.0"
  required_providers {
    aws     = { source = "hashicorp/aws", version = ">= 5.40" }
    archive = { source = "hashicorp/archive", version = ">= 2.4.0" }
  }
}

provider "aws" { 
  region = var.region
}

locals {
  cw_namespace   = "Personal/FinOps"
  data_bucket    = "${var.project}-data-${var.account_id}"
  site_bucket    = "${var.project}-site-${var.account_id}"
  collector_name = "${var.project}-daily-collector"
  poller_name    = "${var.project}-metrics-poller"
  dashboard_name = "${var.project}-kpis"
  sns_topic_name = "${var.project}-anomalies"
}

# ===== SNS Topic for Anomaly Alerts =====
resource "aws_sns_topic" "anomalies" {
  name = local.sns_topic_name
}

# Optional email subscription
resource "aws_sns_topic_subscription" "email" {
  count     = var.sns_email == "" ? 0 : 1
  topic_arn = aws_sns_topic.anomalies.arn
  protocol  = "email"
  endpoint  = var.sns_email
}

# ===== S3 Buckets =====
# Data bucket for CSV and internal data
resource "aws_s3_bucket" "data" {
  bucket        = local.data_bucket
  force_destroy = true
}

# Static site bucket
resource "aws_s3_bucket" "site" {
  bucket        = local.site_bucket
  force_destroy = true
}

resource "aws_s3_bucket_website_configuration" "site" {
  bucket = aws_s3_bucket.site.bucket
  index_document {
    suffix = "index.html"
  }
}

# Disable Block Public Access for the site bucket (needed for public website)
resource "aws_s3_bucket_public_access_block" "site" {
  bucket = aws_s3_bucket.site.id

  block_public_acls       = false
  block_public_policy     = false
  ignore_public_acls      = false
  restrict_public_buckets = false
}

# Public read for public/* only
data "aws_iam_policy_document" "site_policy" {
  statement {
    sid = "PublicReadPublicPrefix"
    principals {
      type        = "AWS"
      identifiers = ["*"]
    }
    actions   = ["s3:GetObject"]
    resources = [
      "${aws_s3_bucket.site.arn}/public/*",
      "${aws_s3_bucket.site.arn}/index.html"
    ]
  }
}

resource "aws_s3_bucket_policy" "site" {
  bucket = aws_s3_bucket.site.id
  policy = data.aws_iam_policy_document.site_policy.json
  
  depends_on = [aws_s3_bucket_public_access_block.site]
}

# Upload the static page
resource "aws_s3_object" "site_index" {
  bucket       = aws_s3_bucket.site.bucket
  key          = "index.html"
  content_type = "text/html"
  source       = "${path.module}/../site/index.html"
  etag         = filemd5("${path.module}/../site/index.html")
}

# ===== IAM Roles and Policies =====
data "aws_iam_policy_document" "assume" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["lambda.amazonaws.com"]
    }
  }
}

# IAM for collector lambda
resource "aws_iam_role" "collector" {
  name               = "${var.project}-collector-role"
  assume_role_policy = data.aws_iam_policy_document.assume.json
}

data "aws_iam_policy_document" "collector_doc" {
  statement {
    sid       = "Logs"
    actions   = ["logs:CreateLogGroup", "logs:CreateLogStream", "logs:PutLogEvents"]
    resources = ["*"]
  }
  statement {
    sid       = "PutMetrics"
    actions   = ["cloudwatch:PutMetricData", "cloudwatch:GetMetricStatistics"]
    resources = ["*"]
  }
  statement {
    sid       = "CostExplorer"
    actions   = ["ce:GetCostAndUsage", "ce:GetDimensionValues"]
    resources = ["*"]
  }
  statement {
    sid       = "EC2Read"
    actions   = ["ec2:DescribeVolumes", "ec2:DescribeSnapshots", "ec2:DescribeImages", "ec2:DescribeTags"]
    resources = ["*"]
  }
  statement {
    sid       = "LogsRead"
    actions   = ["logs:DescribeLogGroups"]
    resources = ["*"]
  }
  statement {
    sid     = "S3Data"
    actions = ["s3:PutObject", "s3:GetObject", "s3:ListBucket"]
    resources = [
      "arn:aws:s3:::${local.data_bucket}",
      "arn:aws:s3:::${local.data_bucket}/*",
      "arn:aws:s3:::${local.site_bucket}",
      "arn:aws:s3:::${local.site_bucket}/*"
    ]
  }
  statement {
    sid       = "SNSPublish"
    actions   = ["sns:Publish"]
    resources = [aws_sns_topic.anomalies.arn]
  }
  statement {
    sid       = "STSGetCallerIdentity"
    actions   = ["sts:GetCallerIdentity"]
    resources = ["*"]
  }
}

resource "aws_iam_policy" "collector" {
  name   = "${var.project}-collector-policy"
  policy = data.aws_iam_policy_document.collector_doc.json
}

resource "aws_iam_role_policy_attachment" "collector_attach" {
  role       = aws_iam_role.collector.name
  policy_arn = aws_iam_policy.collector.arn
}

# IAM for poller lambda
resource "aws_iam_role" "poller" {
  name               = "${var.project}-poller-role"
  assume_role_policy = data.aws_iam_policy_document.assume.json
}

data "aws_iam_policy_document" "poller_doc" {
  statement {
    sid       = "Logs"
    actions   = ["logs:CreateLogGroup", "logs:CreateLogStream", "logs:PutLogEvents"]
    resources = ["*"]
  }
  statement {
    sid       = "CW"
    actions   = ["cloudwatch:GetMetricStatistics", "cloudwatch:ListMetrics", "cloudwatch:PutMetricData"]
    resources = ["*"]
  }
  statement {
    sid       = "ELBv2"
    actions   = ["elasticloadbalancing:DescribeTargetGroups", "elasticloadbalancing:DescribeLoadBalancers"]
    resources = ["*"]
  }
}

resource "aws_iam_policy" "poller" {
  name   = "${var.project}-poller-policy"
  policy = data.aws_iam_policy_document.poller_doc.json
}

resource "aws_iam_role_policy_attachment" "poller_attach" {
  role       = aws_iam_role.poller.name
  policy_arn = aws_iam_policy.poller.arn
}

# ===== Lambda Functions =====
# Package Lambda code
data "archive_file" "lambda_zip" {
  type        = "zip"
  source_dir  = "${path.module}/../lambda"
  output_path = "${path.module}/lambda.zip"
}

resource "aws_lambda_function" "collector" {
  function_name    = local.collector_name
  role             = aws_iam_role.collector.arn
  runtime          = "python3.12"
  handler          = "collector.lambda_handler"
  filename         = data.archive_file.lambda_zip.output_path
  source_code_hash = data.archive_file.lambda_zip.output_base64sha256
  memory_size      = 512
  timeout          = 900
  environment {
    variables = {
      DATA_BUCKET     = local.data_bucket
      SITE_BUCKET     = local.site_bucket
      CW_NAMESPACE    = local.cw_namespace
      ENV_CONFIG_JSON = var.env_config_json
      SNS_TOPIC_ARN   = aws_sns_topic.anomalies.arn
    }
  }
}

resource "aws_lambda_function" "poller" {
  function_name    = local.poller_name
  role             = aws_iam_role.poller.arn
  runtime          = "python3.12"
  handler          = "metrics.lambda_handler"
  filename         = data.archive_file.lambda_zip.output_path
  source_code_hash = data.archive_file.lambda_zip.output_base64sha256
  memory_size      = 256
  timeout          = 120
  environment {
    variables = {
      CW_NAMESPACE         = local.cw_namespace
      ALB_TARGET_GROUP_ARN = var.alb_target_group_arn
      SLO_AVAIL_TARGET     = tostring(var.slo_availability_target)
      LATENCY_OBJECTIVE_MS = tostring(var.latency_objective_ms)
      SLO_WINDOW_DAYS      = tostring(var.slo_window_days)
    }
  }
}

# ===== EventBridge Schedules =====
resource "aws_cloudwatch_event_rule" "daily" {
  name                = "${var.project}-daily"
  schedule_expression = var.daily_cron
}

resource "aws_cloudwatch_event_target" "t_daily" {
  rule = aws_cloudwatch_event_rule.daily.name
  arn  = aws_lambda_function.collector.arn
}

resource "aws_lambda_permission" "p_daily" {
  statement_id  = "AllowDaily"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.collector.function_name
  principal     = "events.amazonaws.com"
  source_arn    = aws_cloudwatch_event_rule.daily.arn
}

resource "aws_cloudwatch_event_rule" "poller" {
  name                = "${var.project}-poller"
  schedule_expression = var.poller_cron
}

resource "aws_cloudwatch_event_target" "t_poller" {
  rule = aws_cloudwatch_event_rule.poller.name
  arn  = aws_lambda_function.poller.arn
}

resource "aws_lambda_permission" "p_poller" {
  statement_id  = "AllowPoller"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.poller.function_name
  principal     = "events.amazonaws.com"
  source_arn    = aws_cloudwatch_event_rule.poller.arn
}

# ===== CloudWatch Dashboard =====
resource "aws_cloudwatch_dashboard" "main" {
  dashboard_name = local.dashboard_name
  dashboard_body = templatefile("${path.module}/dashboard.json", {
    region = var.region
  })
}

# ===== AWS Budgets =====
resource "aws_budgets_budget" "total" {
  count        = var.budget_email == "" ? 0 : 1
  name         = "Total-Monthly-Spend"
  budget_type  = "COST"
  limit_amount = tostring(var.budget_total_usd)
  limit_unit   = "USD"
  time_unit    = "MONTHLY"
  
  notification {
    comparison_operator        = "GREATER_THAN"
    notification_type          = "ACTUAL"
    threshold                  = 80
    threshold_type             = "PERCENTAGE"
    subscriber_email_addresses = [var.budget_email]
  }
}

resource "aws_budgets_budget" "ec2other" {
  count        = var.budget_email == "" ? 0 : 1
  name         = "EC2-Other-Monthly"
  budget_type  = "COST"
  limit_amount = tostring(var.budget_ec2other_usd)
  limit_unit   = "USD"
  time_unit    = "MONTHLY"
  
  cost_filter {
    name   = "Service"
    values = ["EC2 - Other"]
  }
  
  notification {
    comparison_operator        = "GREATER_THAN"
    notification_type          = "ACTUAL"
    threshold                  = 80
    threshold_type             = "PERCENTAGE"
    subscriber_email_addresses = [var.budget_email]
  }
}
