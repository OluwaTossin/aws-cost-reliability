REGION ?= eu-west-1

init:
	cd terraform && terraform init

plan:
	cd terraform && terraform plan -var="account_id=$$(aws sts get-caller-identity --query Account --output text)"

apply:
	cd terraform && terraform apply -auto-approve -var="account_id=$$(aws sts get-caller-identity --query Account --output text)"

destroy:
	cd terraform && terraform destroy -auto-approve -var="account_id=$$(aws sts get-caller-identity --query Account --output text)"

seed:
	aws lambda invoke --function-name finops-lite-daily-collector /tmp/seed.json --region $(REGION) >/dev/null && cat /tmp/seed.json

logs:
	aws logs tail /aws/lambda/finops-lite-daily-collector --follow --region $(REGION)

metrics-logs:
	aws logs tail /aws/lambda/finops-lite-metrics-poller --follow --region $(REGION)

test-local:
	cd scripts && python3 run_local.py

.PHONY: init plan apply destroy seed logs metrics-logs test-local
