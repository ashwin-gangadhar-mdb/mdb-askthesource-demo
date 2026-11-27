#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$ROOT"
PROJECT_ROOT="$(cd "$ROOT/../.." && pwd)"
source "$PROJECT_ROOT/scripts/env.sh"
load_project_env "$PROJECT_ROOT/.env"

for key in TF_VAR_aws_region TF_VAR_expected_account_id TF_VAR_owner TF_VAR_keep_until; do
  if [[ -z "${!key:-}" ]]; then
    echo "Set $key in the repository-root .env before using Terraform. See README.md." >&2
    exit 1
  fi
done

command -v terraform >/dev/null 2>&1 || { echo "Terraform 1.11+ is required." >&2; exit 1; }
command -v aws >/dev/null 2>&1 || { echo "AWS CLI is required for the account identity check." >&2; exit 1; }

actual_account="$(aws sts get-caller-identity --query Account --output text)"
if [[ "$actual_account" != "$TF_VAR_expected_account_id" ]]; then
  echo "Active AWS account $actual_account does not match TF_VAR_expected_account_id." >&2
  exit 1
fi

terraform init
if terraform state list 2>/dev/null | grep -q '^aws_bedrockagentcore_agent_runtime\.'; then
  echo "AgentCore runtimes already exist in this state. Use ./deploy-agentcore.sh to update them, or ./destroy.sh to remove them." >&2
  exit 1
fi
terraform fmt -check -recursive
terraform validate
terraform plan -out=ask-the-source.tfplan
terraform show -no-color ask-the-source.tfplan

echo
echo "Review the plan, tags, account, region, and keep_until date above."
read -r -p 'Type APPLY to create these short-lived TS Team resources: ' approval
if [[ "$approval" != "APPLY" ]]; then
  echo "No resources created. Plan file remains at infra/aws/ask-the-source.tfplan."
  exit 0
fi

terraform apply ask-the-source.tfplan
