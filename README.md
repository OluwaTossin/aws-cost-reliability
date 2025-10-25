# AWS Cost & Reliability Dashboard

> A free-tier friendly personal FinOps dashboard that quantifies hidden AWS cost drains and reliability signals. Built with Lambda, EventBridge, CloudWatch, and S3 static hosting.

**By:** [Oluwatosin Jegede](https://www.linkedin.com/in/oluwatosinjegede/)  
**Portfolio:** [oluwatossin.github.io](https://oluwatossin.github.io/)

---

## 🎯 What This Dashboard Tracks

### Cost Drains (The 3 Hidden Killers)
1. **Inter-AZ Data Transfer** - Cross-availability zone traffic from chatty microservices
2. **NAT Gateway Processing** - Data processing charges from inefficient egress routing
3. **CloudWatch Logs Ingest** - Verbose logging and unlimited retention policies
4. **EBS Zombies** - Unattached volumes and orphaned snapshots from old migrations

### Reliability Signals
- **ALB p95 Latency** - 95th percentile response time
- **HTTP 5xx Error Rate** - Server-side error percentage
- **SLO Burn Rate** - How fast you're consuming your error budget

### Savings Tracking
- **30-Day Realized Savings** - Track actions you've taken and their financial impact

## 📁 Project Structure

```
aws-cost-reliability/
├── terraform/
│   ├── main.tf              # Infrastructure as code
│   ├── backend.tf           # S3 + DynamoDB remote state config
│   ├── variables.tf         # Configuration variables
│   ├── outputs.tf           # Stack outputs
│   └── dashboard.json       # CloudWatch dashboard definition
├── lambda/
│   ├── collector.py         # Daily cost & waste collector
│   └── metrics.py           # Reliability metrics poller (15min)
├── site/
│   ├── index.html           # Static dashboard with Chart.js
│   └── actions/
│       └── actions.json     # Savings actions log
├── scripts/
│   └── run_local.py         # Local testing script
├── setup.sh                 # Automated deployment script
├── teardown.sh              # Automated cleanup script
├── Makefile                 # Deployment shortcuts
├── QUICKSTART.md            # Detailed setup guide
└── README.md                # This file
```

## 🚀 Quick Start

For detailed step-by-step instructions with your specific account, see [QUICKSTART.md](QUICKSTART.md).

### Prerequisites
- AWS Account with admin access
- AWS CLI configured (`aws configure`)
- Terraform >= 1.6.0
- Python 3.12 (for local testing)

### Automated Deployment

The easiest way to get started:

```bash
# Navigate to project directory
cd aws-cost-reliability

# Run the automated setup script
chmod +x setup.sh
./setup.sh
```

This will:
1. ✅ Create S3 bucket for Terraform state (with versioning & encryption)
2. ✅ Create DynamoDB table for state locking
3. ✅ Deploy all infrastructure (Lambda, S3, CloudWatch, EventBridge, SNS)
4. ✅ Upload sample actions log
5. ✅ Seed initial data
6. ✅ Display your dashboard URLs

**Total deployment time:** ~3-5 minutes

### Manual Deployment

### Manual Deployment

If you prefer step-by-step control:

#### 1. Create Backend Resources

```bash
# Create S3 bucket for Terraform state
aws s3api create-bucket \
    --bucket finops-lite-tfstate-<YOUR_ACCOUNT_ID> \
    --region eu-west-1 \
    --create-bucket-configuration LocationConstraint=eu-west-1

# Enable versioning
aws s3api put-bucket-versioning \
    --bucket finops-lite-tfstate-<YOUR_ACCOUNT_ID> \
    --versioning-configuration Status=Enabled

# Create DynamoDB table for state locking
aws dynamodb create-table \
    --table-name finops-lite-tfstate-lock \
    --attribute-definitions AttributeName=LockID,AttributeType=S \
    --key-schema AttributeName=LockID,KeyType=HASH \
    --billing-mode PAY_PER_REQUEST \
    --region eu-west-1
```

#### 2. Deploy Infrastructure

```bash
cd terraform
terraform init
terraform apply -auto-approve \
  -var="account_id=<YOUR_ACCOUNT_ID>" \
  -var="region=eu-west-1"
```

#### 3. Seed Initial Data

```bash
aws lambda invoke \
    --function-name finops-lite-daily-collector \
    --region eu-west-1 \
    /tmp/output.json && cat /tmp/output.json
```

### Access Your Dashboards

After deployment, Terraform outputs will show:

- **CloudWatch Dashboard**: View metrics in AWS Console
- **Public Website**: S3-hosted interactive dashboard with charts
- **SNS Topic ARN**: For anomaly alerts

## 🧹 Cleanup / Teardown

When you're done with the project:

```bash
# Automated teardown
chmod +x teardown.sh
./teardown.sh
```

This destroys all resources and costs you $0.

## 📊 Understanding the Data

### Cost Explorer Metrics
- **Inter-AZ GB**: Cross-AZ data transfer volume
- **NAT GB**: NAT Gateway data processing volume
- Costs are tracked separately (InterAZCost, NATProcessingCost)

### CloudWatch Logs
- **Logs Ingest GB**: Total daily ingestion
- **Top Log Groups**: Shows your top 10 chattiest log groups
- Check retention policies - unlimited retention = unlimited cost

### EBS Waste
- **Unattached Volumes**: Available EBS volumes not attached to instances
- **Orphan Snapshots**: Snapshots > 14 days old not referenced by any AMI

### Reliability (if ALB configured)
- **p95 Latency**: 95th percentile response time in ms
- **5xx Rate**: Percentage of server errors
- **SLO Burn**: Error rate ÷ error budget (e.g., 0.1% ÷ 0.1% = 1x burn)

## 🎬 Tracking Savings Actions

Upload your cost-saving actions to track realized savings:

**1. Create/update the actions log:**

Upload to: `s3://<site-bucket>/actions/actions.json`

Example:
```json
[
  {
    "date": "2025-10-21",
    "env": "prod",
    "label": "Reduce inter-AZ traffic via same-AZ pinning",
    "savings_gbp": 12.7,
    "note": "Configured service mesh to prefer same-AZ backends"
  },
  {
    "date": "2025-10-22",
    "env": "dev",
    "label": "Set CloudWatch Logs retention to 7 days",
    "savings_gbp": 3.1
  },
  {
    "date": "2025-10-23",
    "label": "EBS cleanup",
    "savings_gbp": 6.0
  }
]
```

**2. The collector will:**
- Sum last 30 days of savings
- Publish `SavingsRealizedGBP` to CloudWatch
- Display on the website dashboard (green card)

## 📅 Schedules

- **Daily Collector**: Runs at 06:00 UTC (`cron(0 6 * * ? *)`)
- **Reliability Poller**: Runs every 15 minutes (`cron(0/15 * * * ? *)`)

Customize in `terraform/variables.tf`:
```hcl
variable "daily_cron" {
  default = "cron(0 6 * * ? *)"
}
```

## 🚨 Anomaly Detection

The collector compares today's Inter-AZ and NAT GB to the last 7 days:
- If today's value is ≥ 2 standard deviations above the mean
- An SNS alert is sent to `sns_email`

Example alert:
```json
{
  "date": "2025-10-25",
  "interaz_gb": 45.2,
  "nat_gb": 12.3,
  "zscore_interaz": 2.34,
  "zscore_nat": 1.12,
  "hint": "Check cross-AZ chatty services and NAT egress through endpoints/VPC design."
}
```

## 🔧 Configuration Options

### Variables (terraform/variables.tf)

| Variable | Default | Description |
|----------|---------|-------------|
| `project` | `finops-lite` | Project name prefix |
| `region` | `eu-west-1` | AWS region |
| `account_id` | *(required)* | Your AWS account ID |
| `daily_cron` | `cron(0 6 * * ? *)` | Daily collector schedule |
| `poller_cron` | `cron(0/15 * * * ? *)` | Reliability poller schedule |
| `alb_target_group_arn` | `""` | ALB Target Group ARN for reliability metrics |
| `slo_availability_target` | `0.999` | SLO target (99.9%) |
| `latency_objective_ms` | `800` | Latency SLO in milliseconds |
| `budget_total_usd` | `5` | Monthly total budget |
| `budget_ec2other_usd` | `2` | Monthly EC2-Other budget |
| `budget_email` | `""` | Email for budget alerts |
| `env_config_json` | `""` | Per-environment breakdown config |
| `sns_email` | `""` | Email for anomaly alerts |

### Environment Configuration

To track costs per environment (prod, dev, staging), provide a JSON config:

```json
{
  "environments": [
    {
      "name": "prod",
      "ce_tag_key": "Environment",
      "ce_tag_value": "prod",
      "log_prefix": "/aws/ecs/prod",
      "ebs_tag_key": "Environment",
      "ebs_tag_value": "prod"
    },
    {
      "name": "dev",
      "ce_tag_key": "Environment",
      "ce_tag_value": "dev",
      "log_prefix": "/aws/ecs/dev",
      "ebs_tag_key": "Environment",
      "ebs_tag_value": "dev"
    }
  ]
}
```

Pass via `-var='env_config_json=...'` or in a `.tfvars` file.

The dashboard will show an environment dropdown to switch between All/prod/dev.

## 🧪 Testing Locally

```bash
cd scripts
python3 run_local.py
```

**Note:** Update environment variables in `run_local.py` with your bucket names.

## 📝 Makefile Commands

```bash
make init          # Initialize Terraform
make plan          # Preview changes
make apply         # Deploy stack
make destroy       # Tear down stack
make seed          # Run collector once to seed data
make logs          # Tail collector Lambda logs
make metrics-logs  # Tail poller Lambda logs
make test-local    # Run Lambdas locally
```

## 💰 Cost Estimate

**Free Tier Friendly:**
- **Lambda**: 2 functions × ~50 invocations/day ≈ 1,500 requests/month (Free Tier: 1M requests)
- **S3**: 3 buckets with <10 MB storage (Free Tier: 5 GB)
- **CloudWatch**: Custom metrics + 1 dashboard (Free Tier: 10 metrics, 3 dashboards)
- **EventBridge**: 2 scheduled rules (Free)
- **SNS**: ~5-10 notifications/month (Free Tier: 1,000)
- **DynamoDB**: State locking table with minimal reads/writes (Free Tier: 25 GB storage)

**Expected monthly cost:** $0–$2 USD

This project is designed to stay within AWS Free Tier limits.

## 🔐 IAM Permissions

The Lambdas require:
- **Cost Explorer**: `ce:GetCostAndUsage`, `ce:GetDimensionValues`
- **CloudWatch**: `cloudwatch:PutMetricData`, `cloudwatch:GetMetricStatistics`
- **Logs**: `logs:DescribeLogGroups`
- **EC2**: `ec2:DescribeVolumes`, `ec2:DescribeSnapshots`, `ec2:DescribeImages`
- **S3**: `s3:PutObject`, `s3:GetObject` on site/data buckets
- **SNS**: `sns:Publish` for anomaly alerts
- **ELB**: `elasticloadbalancing:DescribeTargetGroups` for ALB metrics

All defined in `terraform/main.tf`.


## 📚 Future Enhancements

**Cost tracking additions:**
1. **Cost allocation tags** - Track by team/project/service
2. **Reserved Instance coverage** - Monitor RI utilization
3. **Spot instance savings** - Track Spot vs On-Demand delta
4. **S3 storage class analysis** - Find candidates for Glacier/IA
5. **RDS idle instance detection** - Low CPU/connection instances
6. **Lambda cost per function** - Identify expensive functions

**Reliability additions:**
1. **Multi-region latency** - CloudFront or Route53 health checks
2. **DynamoDB throttles** - Track consumed vs provisioned capacity
3. **API Gateway 4xx/5xx** - Frontend error tracking
4. **Step Function failures** - Workflow reliability

## 📄 License

MIT License - use freely, no warranty provided.

## 👨‍💻 Author

**Oluwatosin Jegede**

- LinkedIn: [linkedin.com/in/oluwatosinjegede](https://www.linkedin.com/in/oluwatosinjegede/)
- Portfolio: [oluwatossin.github.io](https://oluwatossin.github.io/)

Built for engineers who want to ship fast AND spend wisely.

Inspired by real-world FinOps challenges: over-chatty microservices, zombie EBS volumes, and log groups with unlimited retention that nobody remembered enabling.

---

## 🤝 Contributing

This is a personal project template. Fork it, customize it, extend it. If you build something cool, share it!

**Questions?** Open an issue or reach out.

**Did this save you money?** Share your results on LinkedIn and tag me!
