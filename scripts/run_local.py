"""
Local test runner for Lambda functions.
Sets up environment variables and runs the handlers locally.
"""
import json
import sys
import os

# Add lambda directory to path
sys.path.insert(0, os.path.join(os.path.dirname(__file__), '..', 'lambda'))

# Set environment variables (update these with your values)
os.environ['AWS_REGION'] = 'eu-west-1'
os.environ['DATA_BUCKET'] = 'finops-lite-data-123456789012'
os.environ['SITE_BUCKET'] = 'finops-lite-site-123456789012'
os.environ['CW_NAMESPACE'] = 'Personal/FinOps'
os.environ['ENV_CONFIG_JSON'] = ''
os.environ['SNS_TOPIC_ARN'] = ''
os.environ['ALB_TARGET_GROUP_ARN'] = ''

from collector import lambda_handler as run_collect
from metrics import lambda_handler as run_metrics

if __name__ == "__main__":
    print("=" * 60)
    print("Running Collector Lambda:")
    print("=" * 60)
    try:
        result = run_collect({}, {})
        print(json.dumps(result, indent=2))
    except Exception as e:
        print(f"Error: {e}")
    
    print("\n" + "=" * 60)
    print("Running Metrics Poller Lambda:")
    print("=" * 60)
    try:
        result = run_metrics({}, {})
        print(json.dumps(result, indent=2))
    except Exception as e:
        print(f"Error: {e}")
