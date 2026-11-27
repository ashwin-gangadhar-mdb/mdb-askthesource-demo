#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$ROOT"
source "$ROOT/scripts/env.sh"
load_project_env "$ROOT/.env"
source "$ROOT/infra/aws/image-tags.sh"
set_image_tags "$ROOT"

for key in TF_VAR_aws_region TF_VAR_expected_account_id; do
  if [[ -z "${!key:-}" ]]; then
    echo "Set $key before building AgentCore images." >&2
    exit 1
  fi
done
command -v aws >/dev/null 2>&1 || { echo "AWS CLI is required." >&2; exit 1; }
command -v docker >/dev/null 2>&1 || { echo "Docker with buildx is required." >&2; exit 1; }
docker buildx version >/dev/null

actual_account="$(aws sts get-caller-identity --query Account --output text)"
if [[ "$actual_account" != "$TF_VAR_expected_account_id" ]]; then
  echo "Active AWS account $actual_account does not match TF_VAR_expected_account_id." >&2
  exit 1
fi

slug="${TF_VAR_project_slug:-ask-the-source}"
region="$TF_VAR_aws_region"
registry="${actual_account}.dkr.ecr.${region}.amazonaws.com"
search_repo="${slug}-search-mcp"
agent_repo="${slug}-agent"
upstream_ref="${AI_SEARCH_UPSTREAM_REF:-ceaa1135cb20622ea1235a40cbf66bc94515692d}"

for repo in "$search_repo" "$agent_repo"; do
  if ! aws ecr describe-repositories --region "$region" --repository-names "$repo" >/dev/null 2>&1; then
    echo "ECR repository $repo is missing. Run ./deploy.sh first, then retry." >&2
    exit 1
  fi
done

image_exists() {
  aws ecr describe-images --region "$region" --repository-name "$1" --image-ids "imageTag=$2" >/dev/null 2>&1
}

aws ecr get-login-password --region "$region" | docker login --username AWS --password-stdin "$registry"

# Tags are immutable and derived from source, so an existing tag already holds this exact build.
if image_exists "$search_repo" "$TF_VAR_search_mcp_image_tag"; then
  echo "SearchaaS image $TF_VAR_search_mcp_image_tag already in ECR; skipping build."
else
  echo "Building pinned MongoDB AI Search commit $upstream_ref as $TF_VAR_search_mcp_image_tag (linux/arm64)..."
  docker buildx build \
    --platform linux/arm64 \
    --provenance=false \
    --build-arg "AI_SEARCH_REF=$upstream_ref" \
    -f services/mongodb-ai-search/Dockerfile \
    -t "${registry}/${search_repo}:${TF_VAR_search_mcp_image_tag}" \
    --push .
fi

if image_exists "$agent_repo" "$TF_VAR_agent_image_tag"; then
  echo "Agent image $TF_VAR_agent_image_tag already in ECR; skipping build."
else
  echo "Building Strands agent runtime as $TF_VAR_agent_image_tag (linux/arm64)..."
  docker buildx build \
    --platform linux/arm64 \
    --provenance=false \
    -f services/agentcore-agent/Dockerfile \
    -t "${registry}/${agent_repo}:${TF_VAR_agent_image_tag}" \
    --push services/agentcore-agent
fi

echo "AgentCore images ready: ${search_repo}:${TF_VAR_search_mcp_image_tag} and ${agent_repo}:${TF_VAR_agent_image_tag}"
