#!/bin/bash

# AWS Cost & Reliability Dashboard - Teardown Script
# Account ID: 455921291596
# Region: eu-west-1

set -e

ACCOUNT_ID="455921291596"
REGION="eu-west-1"
PROJECT="finops-lite"
BUCKET_NAME="${PROJECT}-tfstate-${ACCOUNT_ID}"
DYNAMODB_TABLE="${PROJECT}-tfstate-lock"

echo "=========================================="
echo "AWS FinOps Dashboard Teardown"
echo "Account: ${ACCOUNT_ID}"
echo "Region: ${REGION}"
echo "=========================================="
echo ""

# Step 1: Destroy Terraform infrastructure
echo "🔥 Step 1: Destroying infrastructure..."
cd terraform
terraform destroy -auto-approve \
    -var="account_id=${ACCOUNT_ID}" \
    -var="region=${REGION}"
echo "   ✅ Infrastructure destroyed"
echo ""

# Step 2: Delete DynamoDB table
echo "🗑️  Step 2: Deleting DynamoDB state lock table..."
if aws dynamodb describe-table --table-name "${DYNAMODB_TABLE}" --region "${REGION}" 2>/dev/null; then
    aws dynamodb delete-table \
        --table-name "${DYNAMODB_TABLE}" \
        --region "${REGION}"
    echo "   ✅ Deleted table ${DYNAMODB_TABLE}"
else
    echo "   ℹ️  Table ${DYNAMODB_TABLE} does not exist"
fi
echo ""

# Step 3: Delete S3 state bucket
echo "🗑️  Step 3: Deleting S3 state bucket..."
if aws s3 ls "s3://${BUCKET_NAME}" 2>/dev/null; then
    # Remove all versions first
    echo "   Removing all object versions..."
    aws s3api delete-objects \
        --bucket "${BUCKET_NAME}" \
        --delete "$(aws s3api list-object-versions \
            --bucket "${BUCKET_NAME}" \
            --output json \
            --query '{Objects: Versions[].{Key:Key,VersionId:VersionId}}')" \
        2>/dev/null || true
    
    # Remove delete markers
    aws s3api delete-objects \
        --bucket "${BUCKET_NAME}" \
        --delete "$(aws s3api list-object-versions \
            --bucket "${BUCKET_NAME}" \
            --output json \
            --query '{Objects: DeleteMarkers[].{Key:Key,VersionId:VersionId}}')" \
        2>/dev/null || true
    
    # Delete the bucket
    aws s3 rb "s3://${BUCKET_NAME}" --force
    echo "   ✅ Deleted bucket ${BUCKET_NAME}"
else
    echo "   ℹ️  Bucket ${BUCKET_NAME} does not exist"
fi
echo ""

echo "=========================================="
echo "✅ TEARDOWN COMPLETE!"
echo "=========================================="
echo ""
echo "All resources have been removed."
echo ""
