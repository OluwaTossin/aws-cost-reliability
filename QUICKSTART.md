# Quick Start Guide - Account 455921291596

## Prerequisites Check

```bash
# Verify AWS CLI is configured
aws sts get-caller-identity

# Should show Account: 455921291596
```

## Option A: Automated Setup (Recommended)

Run the complete setup script:

```bash
cd ~/Desktop/projects/aws-cost-reliability
chmod +x setup.sh
./setup.sh
```

This will:
1. Create S3 bucket for Terraform state
2. Create DynamoDB table for state locking
3. Initialize Terraform with remote backend
4. Deploy all infrastructure
5. Upload sample actions log
6. Seed initial data
7. Display dashboard URLs

**Total time: ~3-5 minutes**

## Option B: Manual Step-by-Step

### Step 1: Create Backend Resources

```bash
# Create S3 bucket for state
aws s3api create-bucket \
    --bucket finops-lite-tfstate-455921291596 \
    --region eu-west-1 \
    --create-bucket-configuration LocationConstraint=eu-west-1

# Enable versioning
aws s3api put-bucket-versioning \
    --bucket finops-lite-tfstate-455921291596 \
    --versioning-configuration Status=Enabled

# Enable encryption
aws s3api put-bucket-encryption \
    --bucket finops-lite-tfstate-455921291596 \
    --server-side-encryption-configuration '{
        "Rules": [{
            "ApplyServerSideEncryptionByDefault": {
                "SSEAlgorithm": "AES256"
            }
        }]
    }'

# Block public access
aws s3api put-public-access-block \
    --bucket finops-lite-tfstate-455921291596 \
    --public-access-block-configuration \
        "BlockPublicAcls=true,IgnorePublicAcls=true,BlockPublicPolicy=true,RestrictPublicBuckets=true"

# Create DynamoDB table
aws dynamodb create-table \
    --table-name finops-lite-tfstate-lock \
    --attribute-definitions AttributeName=LockID,AttributeType=S \
    --key-schema AttributeName=LockID,KeyType=HASH \
    --billing-mode PAY_PER_REQUEST \
    --region eu-west-1

# Wait for table to be ready
aws dynamodb wait table-exists \
    --table-name finops-lite-tfstate-lock \
    --region eu-west-1
```

### Step 2: Initialize Terraform

```bash
cd terraform
terraform init
```

### Step 3: Deploy Infrastructure

```bash
terraform apply -auto-approve \
    -var="account_id=455921291596" \
    -var="region=eu-west-1"
```

**Optional: Add email alerts**

```bash
terraform apply -auto-approve \
    -var="account_id=455921291596" \
    -var="region=eu-west-1" \
    -var="budget_email=your@email.com" \
    -var="sns_email=your@email.com"
```

### Step 4: Upload Actions Log

```bash
# Get the site bucket name from outputs
SITE_BUCKET=$(terraform output -raw site_url | sed 's/http:\/\///' | cut -d'.' -f1)

# Upload sample actions
aws s3 cp ../site/actions/actions.json s3://${SITE_BUCKET}/actions/actions.json
```

### Step 5: Seed Initial Data

```bash
# Get collector function name
COLLECTOR_FN=$(terraform output -raw collector_fn)

# Invoke it once
aws lambda invoke \
    --function-name ${COLLECTOR_FN} \
    --region eu-west-1 \
    /tmp/seed-output.json

# View the response
cat /tmp/seed-output.json
```

### Step 6: Get Your Dashboard URLs

```bash
terraform output
```

## Access Your Dashboards

After deployment, you'll see outputs like:

```
collector_fn = "finops-lite-daily-collector"
dashboard = "https://eu-west-1.console.aws.amazon.com/cloudwatch/home?region=eu-west-1#dashboards:name=finops-lite-kpis"
data_bucket = "finops-lite-data-455921291596"
poller_fn = "finops-lite-metrics-poller"
site_url = "http://finops-lite-site-455921291596.s3-website-eu-west-1.amazonaws.com"
sns_topic_arn = "arn:aws:sns:eu-west-1:455921291596:finops-lite-anomalies"
```

**🎯 Open these URLs:**

1. **CloudWatch Dashboard**: Click the `dashboard` URL
2. **Public Website**: Click the `site_url` URL

## Wait for Data

- The collector runs daily at 06:00 UTC
- You've seeded initial data, so you should see metrics immediately
- Refresh the website after 2-3 minutes

## Take Screenshots

### CloudWatch Dashboard
1. Open the dashboard URL
2. You'll see two panels:
   - **FinOps Cost Drivers**: Inter-AZ, NAT, Logs, EBS, Savings
   - **Reliability Signals**: Latency, 5xx Rate, SLO Burn

### Public Website
1. Open the site_url
2. You'll see:
   - 4 KPI cards (Inter-AZ, NAT, Logs, EBS)
   - Savings card (30-day total)
   - Cost breakdown cards
   - Top log groups chart
   - Cost drivers chart
   - Environment dropdown (if configured)

## Monitoring Commands

```bash
# Watch collector logs
aws logs tail /aws/lambda/finops-lite-daily-collector --follow --region eu-west-1

# Watch metrics poller logs
aws logs tail /aws/lambda/finops-lite-metrics-poller --follow --region eu-west-1

# Run collector manually
aws lambda invoke \
    --function-name finops-lite-daily-collector \
    --region eu-west-1 \
    /tmp/output.json && cat /tmp/output.json
```

## Teardown When Done

### Automated Teardown

```bash
cd ~/Desktop/projects/aws-cost-reliability
chmod +x teardown.sh
./teardown.sh
```

### Manual Teardown

```bash
cd terraform

# Destroy infrastructure
terraform destroy -auto-approve \
    -var="account_id=455921291596" \
    -var="region=eu-west-1"

# Delete DynamoDB table
aws dynamodb delete-table \
    --table-name finops-lite-tfstate-lock \
    --region eu-west-1

# Delete S3 state bucket (with all versions)
aws s3api delete-objects \
    --bucket finops-lite-tfstate-455921291596 \
    --delete "$(aws s3api list-object-versions \
        --bucket finops-lite-tfstate-455921291596 \
        --output json \
        --query '{Objects: Versions[].{Key:Key,VersionId:VersionId}}')"

aws s3 rb s3://finops-lite-tfstate-455921291596 --force
```

## Troubleshooting

### "Bucket already exists"
If the state bucket exists from a previous run:
```bash
terraform init -reconfigure
```

### "No data in dashboard"
Run the collector manually:
```bash
aws lambda invoke \
    --function-name finops-lite-daily-collector \
    --region eu-west-1 \
    /tmp/out.json && cat /tmp/out.json
```

### "Access Denied on Cost Explorer"
The IAM user/role needs `ce:GetCostAndUsage` permission. This may take a few minutes to propagate after deployment.

### "Website shows 404"
Wait 2-3 minutes for the collector to write `public/latest.json`, then refresh.

## Cost Estimate

This project stays within AWS Free Tier:
- **S3**: 3 buckets, <10 MB total
- **Lambda**: ~50 invocations/day
- **DynamoDB**: <10 writes/day
- **CloudWatch**: Custom metrics + 1 dashboard

**Expected cost: $0-$2/month**
