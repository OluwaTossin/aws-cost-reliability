#!/bin/bash

# AWS Cost & Reliability Dashboard - Complete Setup Script
# Account ID: 455921291596
# Region: eu-west-1

set -e  # Exit on error

ACCOUNT_ID="455921291596"
REGION="eu-west-1"
PROJECT="finops-lite"
BUCKET_NAME="${PROJECT}-tfstate-${ACCOUNT_ID}"
DYNAMODB_TABLE="${PROJECT}-tfstate-lock"

echo "=========================================="
echo "AWS FinOps Dashboard Setup"
echo "Account: ${ACCOUNT_ID}"
echo "Region: ${REGION}"
echo "=========================================="
echo ""

# Step 1: Create S3 bucket for Terraform state
echo "📦 Step 1: Creating S3 bucket for Terraform state..."
if aws s3 ls "s3://${BUCKET_NAME}" 2>/dev/null; then
    echo "   ✅ Bucket ${BUCKET_NAME} already exists"
else
    aws s3api create-bucket \
        --bucket "${BUCKET_NAME}" \
        --region "${REGION}" \
        --create-bucket-configuration LocationConstraint="${REGION}"
    echo "   ✅ Created bucket ${BUCKET_NAME}"
fi

# Enable versioning
echo "   Enabling versioning..."
aws s3api put-bucket-versioning \
    --bucket "${BUCKET_NAME}" \
    --versioning-configuration Status=Enabled

# Enable encryption
echo "   Enabling encryption..."
aws s3api put-bucket-encryption \
    --bucket "${BUCKET_NAME}" \
    --server-side-encryption-configuration '{
        "Rules": [{
            "ApplyServerSideEncryptionByDefault": {
                "SSEAlgorithm": "AES256"
            }
        }]
    }'

# Block public access
echo "   Blocking public access..."
aws s3api put-public-access-block \
    --bucket "${BUCKET_NAME}" \
    --public-access-block-configuration \
        "BlockPublicAcls=true,IgnorePublicAcls=true,BlockPublicPolicy=true,RestrictPublicBuckets=true"

echo "   ✅ S3 bucket configured"
echo ""

# Step 2: Create DynamoDB table for state locking
echo "🔒 Step 2: Creating DynamoDB table for state locking..."
if aws dynamodb describe-table --table-name "${DYNAMODB_TABLE}" --region "${REGION}" 2>/dev/null; then
    echo "   ✅ Table ${DYNAMODB_TABLE} already exists"
else
    aws dynamodb create-table \
        --table-name "${DYNAMODB_TABLE}" \
        --attribute-definitions AttributeName=LockID,AttributeType=S \
        --key-schema AttributeName=LockID,KeyType=HASH \
        --billing-mode PAY_PER_REQUEST \
        --region "${REGION}"
    
    echo "   Waiting for table to be active..."
    aws dynamodb wait table-exists --table-name "${DYNAMODB_TABLE}" --region "${REGION}"
    echo "   ✅ Created table ${DYNAMODB_TABLE}"
fi
echo ""

# Step 3: Initialize Terraform
echo "🔧 Step 3: Initializing Terraform..."
cd terraform
terraform init
echo "   ✅ Terraform initialized"
echo ""

# Step 4: Deploy infrastructure
echo "🚀 Step 4: Deploying infrastructure..."
terraform apply -auto-approve \
    -var="account_id=${ACCOUNT_ID}" \
    -var="region=${REGION}"

echo ""
echo "   ✅ Infrastructure deployed"
echo ""

# Step 5: Upload sample actions log
echo "💰 Step 5: Uploading sample actions log..."
SITE_BUCKET=$(terraform output -raw site_url | sed 's/http:\/\///' | cut -d'.' -f1)
aws s3 cp ../site/actions/actions.json "s3://${SITE_BUCKET}/actions/actions.json"
echo "   ✅ Actions log uploaded"
echo ""

# Step 6: Seed initial data
echo "📊 Step 6: Seeding initial data..."
COLLECTOR_FN=$(terraform output -raw collector_fn)
aws lambda invoke \
    --function-name "${COLLECTOR_FN}" \
    --region "${REGION}" \
    /tmp/seed-output.json > /dev/null

if [ -f /tmp/seed-output.json ]; then
    echo "   Lambda response:"
    cat /tmp/seed-output.json | jq '.'
    rm /tmp/seed-output.json
fi
echo "   ✅ Initial data seeded"
echo ""

# Display outputs
echo "=========================================="
echo "✨ DEPLOYMENT COMPLETE!"
echo "=========================================="
echo ""
terraform output
echo ""
echo "📋 Next Steps:"
echo ""
echo "1. 📊 CloudWatch Dashboard:"
terraform output dashboard
echo ""
echo "2. 🌐 Public Website:"
terraform output site_url
echo ""
echo "3. 📧 Confirm SNS subscriptions in your email (if configured)"
echo ""
echo "4. 🔄 Wait ~5 minutes, then refresh the website to see data"
echo ""
echo "=========================================="
echo "To destroy everything later, run:"
echo "  cd terraform && terraform destroy -auto-approve -var=\"account_id=${ACCOUNT_ID}\""
echo "=========================================="
