#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$ROOT"
PROJECT_ROOT="$(cd "$ROOT/../.." && pwd)"
source "$PROJECT_ROOT/scripts/env.sh"
load_project_env "$PROJECT_ROOT/.env"
source "$ROOT/image-tags.sh"
set_image_tags "$PROJECT_ROOT"
echo "Image tags for this deploy: search MCP=$TF_VAR_search_mcp_image_tag, agent=$TF_VAR_agent_image_tag"

export TF_VAR_enable_agentcore=true
export TF_VAR_destroying=false

for key in TF_VAR_aws_region TF_VAR_expected_account_id TF_VAR_owner TF_VAR_keep_until \
  TF_VAR_atlas_vector_index TF_VAR_search_planner_model_id \
  TF_VAR_agent_model_id TF_VAR_bedrock_model_arns TF_VAR_ui_origin; do
  if [[ -z "${!key:-}" ]]; then
    echo "Set $key before deploying AgentCore. See infra/aws/README.md." >&2
    exit 1
  fi
done

[[ -n "${ATLAS_URI:-}" ]] || { echo "Set ATLAS_URI in .env to create or verify the Atlas Search indexes." >&2; exit 1; }
if [[ "${TF_VAR_create_atlas_uri_secret:-false}" == "true" ]]; then
  export TF_VAR_atlas_uri="$ATLAS_URI"
else
  [[ -n "${TF_VAR_atlas_uri_secret_arn:-}" ]] || { echo "Set TF_VAR_atlas_uri_secret_arn or enable TF_VAR_create_atlas_uri_secret." >&2; exit 1; }
fi

if [[ "${TF_VAR_enable_cognito_auth:-false}" == "true" ]]; then
  if [[ -z "${TF_VAR_cognito_domain_prefix:-}" ]]; then
    echo "Set TF_VAR_cognito_domain_prefix in .env to a globally unique Cognito hosted-login prefix." >&2
    exit 1
  fi
else
  for key in TF_VAR_mcp_oidc_discovery_url TF_VAR_mcp_oauth_client_id TF_VAR_mcp_oauth_client_secret TF_VAR_jwt_issuer_url TF_VAR_jwt_audience; do
    if [[ -z "${!key:-}" ]]; then
      echo "Set $key for your existing OIDC provider, or set TF_VAR_enable_cognito_auth=true and TF_VAR_cognito_domain_prefix." >&2
      exit 1
    fi
  done
fi

command -v terraform >/dev/null 2>&1 || { echo "Terraform 1.11+ is required." >&2; exit 1; }
command -v aws >/dev/null 2>&1 || { echo "AWS CLI is required." >&2; exit 1; }
command -v docker >/dev/null 2>&1 || { echo "Docker with buildx is required." >&2; exit 1; }
command -v node >/dev/null 2>&1 || { echo "Node.js 20+ is required to prepare Atlas Search indexes." >&2; exit 1; }

actual_account="$(aws sts get-caller-identity --query Account --output text)"
if [[ "$actual_account" != "$TF_VAR_expected_account_id" ]]; then
  echo "Active AWS account $actual_account does not match TF_VAR_expected_account_id." >&2
  exit 1
fi

slug="${TF_VAR_project_slug:-ask-the-source}"
for repo in "${slug}-search-mcp" "${slug}-agent"; do
  if ! aws ecr describe-repositories --region "$TF_VAR_aws_region" --repository-names "$repo" >/dev/null 2>&1; then
    echo "ECR repository $repo is missing. Run ./deploy.sh and confirm the foundation plan first." >&2
    exit 1
  fi
done

terraform init
terraform fmt -check -recursive
terraform validate
"$PROJECT_ROOT/infra/aws/build-bff.sh"
terraform plan -out=ask-the-source-agentcore.tfplan
terraform show -no-color ask-the-source-agentcore.tfplan

echo
echo "This creates or verifies Atlas Search indexes and creates two tagged AgentCore runtimes and an Identity OAuth credential provider."
echo "Review the TS Team tags, 30-day keep_until, Atlas secret ARN, OAuth issuer/client, model ARNs, and image tag."
read -r -p 'Type DEPLOY_AGENTCORE to push images and apply this plan: ' approval
if [[ "$approval" != "DEPLOY_AGENTCORE" ]]; then
  echo "No images pushed and no AgentCore resources created."
  exit 0
fi

(cd "$PROJECT_ROOT" && TF_VAR_atlas_database="${TF_VAR_atlas_database:-publisher}" node scripts/prepare-atlas-indexes.js)
"$ROOT/build-agentcore-images.sh"
terraform apply ask-the-source-agentcore.tfplan
terraform output search_mcp_runtime_arn
terraform output search_mcp_invocation_url
terraform output strands_agent_runtime_arn
terraform output strands_agent_invocation_url
terraform output bff_api_url
