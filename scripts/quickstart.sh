#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"
source "$ROOT/scripts/env.sh"
load_project_env "$ROOT/.env"

fail() { echo "Quickstart: $*" >&2; exit 1; }
require() { [[ -n "${!1:-}" ]] || fail "Set $1 in .env. See README.md."; }

[[ -f "$ROOT/.env" ]] || fail "Create .env from .env.example and fill in the required values first."
chmod 600 "$ROOT/.env"
export TF_VAR_ui_origin="${TF_VAR_ui_origin:-https://quickstart-placeholder.invalid}"
for tool in aws terraform docker npm node python3; do command -v "$tool" >/dev/null 2>&1 || fail "$tool is required."; done
docker info >/dev/null 2>&1 || fail "Start Docker Desktop (Buildx is used to build ARM64 AgentCore images)."
docker buildx version >/dev/null 2>&1 || fail "Docker Buildx is required for ARM64 AgentCore images."
terraform version -json | node -e 'let s="";process.stdin.on("data",x=>s+=x).on("end",()=>{const v=JSON.parse(s).terraform_version.split(".").map(Number);process.exit((v[0]>1||(v[0]===1&&v[1]>=11))?0:1)})' || fail "Terraform 1.11 or later is required."

for key in TF_VAR_aws_region TF_VAR_expected_account_id TF_VAR_owner TF_VAR_keep_until \
  TF_VAR_search_planner_model_id \
  TF_VAR_agent_model_id TF_VAR_bedrock_model_arns TF_VAR_ui_origin TF_VAR_cognito_domain_prefix \
  ATLAS_URI; do
  require "$key"
done

[[ "$ATLAS_URI" != *"USER:PASSWORD@CLUSTER"* ]] || fail "Replace the ATLAS_URI example with your existing Atlas URI."
[[ "$TF_VAR_expected_account_id" != "123456789012" ]] || fail "Replace the AWS account ID example with the approved TS Team account."
[[ "$TF_VAR_owner" != "first.last" ]] || fail "Replace the owner example with your lowercase first.last value."
[[ "$TF_VAR_cognito_domain_prefix" != "choose-a-globally-unique-prefix" ]] || fail "Choose a globally unique Cognito domain prefix."
[[ "$TF_VAR_search_planner_model_id" != "approved-planner-model-id" && "$TF_VAR_agent_model_id" != "approved-agent-model-id" ]] || fail "Replace the Bedrock model ID examples."
[[ "$TF_VAR_bedrock_model_arns" != *"YOUR_MODEL"* ]] || fail "Replace the Bedrock model ARN example with approved model/inference-profile ARNs."

actual_account="$(aws sts get-caller-identity --query Account --output text)"
[[ "$actual_account" == "$TF_VAR_expected_account_id" ]] || fail "Current AWS account $actual_account differs from TF_VAR_expected_account_id."

export TF_VAR_enable_agentcore=true
export TF_VAR_enable_cognito_auth=true
export TF_VAR_create_atlas_uri_secret=true
export TF_VAR_atlas_uri="$ATLAS_URI"
export TF_VAR_atlas_database="${TF_VAR_atlas_database:-ask_source_quickstart}"
source "$ROOT/infra/aws/image-tags.sh"
set_image_tags "$ROOT"

echo "Checking Atlas access and validating ${TF_VAR_atlas_database}.${TF_VAR_atlas_collection:-digital_asset_odv}..."
npm ci
node scripts/prepare-atlas.js
npm run build:bff

cd "$ROOT/infra/aws"
terraform init
terraform fmt -check -recursive
terraform validate

echo
state_resources="$(terraform state list 2>/dev/null || true)"
if grep -q '^aws_ecr_repository\.search_mcp$' <<<"$state_resources" \
  && grep -q '^aws_ecr_repository\.agent$' <<<"$state_resources"; then
  echo "Phase 1 foundation already exists in this Terraform state; reusing it."
else
  echo "Phase 1 plan: short-lived foundation, private S3 UI bucket, and ECR repositories."
  export TF_VAR_enable_agentcore=false
  export TF_VAR_enable_cognito_auth=false
  export TF_VAR_create_atlas_uri_secret=false
  terraform plan -out=quickstart-foundation.tfplan
  terraform show -no-color quickstart-foundation.tfplan
  read -r -p 'Type CREATE_FOUNDATION to apply this plan: ' approval
  [[ "$approval" == "CREATE_FOUNDATION" ]] || fail "Foundation was not applied."
  terraform apply quickstart-foundation.tfplan
fi

echo
echo "Building source-pinned ARM64 images and pushing them to this account's ECR repositories."
"$ROOT/infra/aws/build-agentcore-images.sh"

export TF_VAR_enable_agentcore=true
export TF_VAR_enable_cognito_auth=true
export TF_VAR_create_atlas_uri_secret=true
export TF_VAR_atlas_uri="$ATLAS_URI"

echo
echo "Phase 2 plan: private AgentCore VPC, Cognito, runtimes, BFF, and CloudFront."
echo "After approval, the MongoDB driver will create or verify the Atlas Search indexes."
terraform plan -out=quickstart-app.tfplan
terraform show -no-color quickstart-app.tfplan
read -r -p 'Type DEPLOY_QUICKSTART to create the full AWS/Atlas quickstart: ' approval
[[ "$approval" == "DEPLOY_QUICKSTART" ]] || fail "Application resources were not applied. Foundation/ECR remain; use infra/aws/destroy.sh to remove them if not needed."
node "$ROOT/scripts/prepare-atlas-indexes.js"
terraform apply quickstart-app.tfplan

ui_url="$(terraform output -raw quickstart_ui_url)"
current_origin="${TF_VAR_ui_origin:-}"
export TF_VAR_ui_origin="$ui_url"
python3 - "$ROOT/.env" "$ui_url" <<'PY'
from pathlib import Path
import sys

path = Path(sys.argv[1])
value = sys.argv[2]
lines = path.read_text().splitlines()
key = "TF_VAR_ui_origin="
for index, line in enumerate(lines):
    if line.startswith(key):
        lines[index] = key + value
        break
else:
    lines.append(key + value)
path.write_text("\n".join(lines) + "\n")
path.chmod(0o600)
PY

if [[ "$current_origin" != "$ui_url" ]]; then
  echo
  echo "Updating API CORS and Cognito callback/logout URLs to the deployed CloudFront origin: $ui_url"
  terraform plan -out=quickstart-origin.tfplan
  terraform show -no-color quickstart-origin.tfplan
  read -r -p 'Type UPDATE_UI_ORIGIN to apply the CloudFront callback configuration: ' approval
  [[ "$approval" == "UPDATE_UI_ORIGIN" ]] || fail "Origin update skipped. Re-run this quickstart to finish the callback update."
  terraform apply quickstart-origin.tfplan
else
  echo "Cognito callbacks and API CORS already match the CloudFront UI origin."
fi

cognito_domain="$(terraform output -raw cognito_login_domain)"
cognito_client="$(terraform output -raw cognito_web_client_id)"
cd "$ROOT"
VITE_APP_MODE=cloud \
VITE_API_BASE_URL= \
VITE_COGNITO_DOMAIN="$cognito_domain" \
VITE_COGNITO_CLIENT_ID="$cognito_client" \
VITE_COGNITO_REDIRECT_URI="$ui_url/" \
VITE_COGNITO_LOGOUT_URI="$ui_url/" \
VITE_SYNTHETIC_DATA="${QUICKSTART_SEED_SAMPLE:-true}" \
npm run build

bucket="$(cd "$ROOT/infra/aws" && terraform output -raw static_ui_bucket)"
distribution_id="$(cd "$ROOT/infra/aws" && terraform output -raw quickstart_cloudfront_distribution_id)"
aws s3 cp dist/index.html "s3://${bucket}/index.html" --content-type text/html --cache-control 'no-cache, no-store, must-revalidate'
aws s3 sync dist/assets "s3://${bucket}/assets" --cache-control 'public, max-age=31536000, immutable'
aws cloudfront create-invalidation --distribution-id "$distribution_id" --paths '/*' >/dev/null

echo
echo "Quickstart deployed: $ui_url"
echo "Atlas egress IP (manage Atlas Network Access yourself): $(cd "$ROOT/infra/aws" && terraform output -raw agentcore_nat_egress_ip)"
echo "Sign in with an admin-provisioned Cognito user carrying a custom:org_id attribute."
echo "Both Atlas Search indexes are ready."
