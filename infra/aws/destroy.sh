#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$ROOT"
PROJECT_ROOT="$(cd "$ROOT/../.." && pwd)"
source "$PROJECT_ROOT/scripts/env.sh"
load_project_env "$PROJECT_ROOT/.env"
export TF_VAR_destroying=true

for key in TF_VAR_aws_region TF_VAR_expected_account_id TF_VAR_owner TF_VAR_keep_until; do
  if [[ -z "${!key:-}" ]]; then
    echo "Set $key to the same values used for deployment before destroying this Terraform stack." >&2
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
state_resources="$(terraform state list)"
if grep -Eq '^mongodbatlas_(project_ip_access_list\.agentcore_nat|search_index\.(text_vector|fulltext))(\[|$)' <<<"$state_resources"; then
  echo "Legacy Atlas resources are still in Terraform state; a destroy plan would delete them." >&2
  echo "First review and apply a normal plan to relinquish them without deletion. See infra/aws/README.md." >&2
  exit 1
fi
if grep -Eq '^aws_cognito_user_pool\.ask_source(\[|$)' <<<"$state_resources"; then
  export TF_VAR_enable_cognito_auth=true
  echo "Cognito resources found in state; using their OAuth client credentials for destroy planning."
fi
if grep -q '^aws_bedrockagentcore_agent_runtime\.' <<<"$state_resources"; then
  export TF_VAR_enable_agentcore=true
  echo "AgentCore resources found in state; planning their deletion too."
  command -v npm >/dev/null 2>&1 || { echo "npm is required to rebuild the Lambda package for destroy planning." >&2; exit 1; }
  (cd "$ROOT/../.." && npm run build:bff)
fi
terraform plan -destroy -out=ask-the-source-destroy.tfplan
terraform show -no-color ask-the-source-destroy.tfplan

echo
echo "Destroy removes this Terraform stack, including AgentCore runtimes and ECR images if deployed."
echo "The S3 bucket is not force-destroyed; empty it first if it contains files."
read -r -p 'Type DESTROY to apply this exact destroy plan: ' approval
if [[ "$approval" != "DESTROY" ]]; then
  echo "No resources destroyed."
  exit 0
fi

terraform apply ask-the-source-destroy.tfplan
