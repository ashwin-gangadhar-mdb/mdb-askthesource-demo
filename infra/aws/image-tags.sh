#!/usr/bin/env bash
# Derive immutable image tags from each image's build inputs.
# Same source => same tag (no runtime change); any change => new tag (runtime updates).
# Explicit TF_VAR_*_image_tag values take precedence.

# Usage: compute_source_tag <prefix> <extra-input> <path>...
compute_source_tag() {
  local prefix="$1" extra="$2"
  shift 2
  local digest
  digest="$(
    {
      find "$@" -type f ! -path '*/__pycache__/*' ! -name '*.pyc' ! -name '.DS_Store' -print0 \
        | LC_ALL=C sort -z \
        | xargs -0 shasum -a 256
      printf '%s\n' "$extra"
    } | shasum -a 256 | cut -c1-12
  )"
  printf '%s-%s' "$prefix" "$digest"
}

# Usage: set_image_tags <project-root>
set_image_tags() {
  local project_root="$1"
  local upstream_ref="${AI_SEARCH_UPSTREAM_REF:-ceaa1135cb20622ea1235a40cbf66bc94515692d}"
  if [[ -z "${TF_VAR_search_mcp_image_tag:-}" ]]; then
    TF_VAR_search_mcp_image_tag="$(cd "$project_root" && compute_source_tag mcp "$upstream_ref" services/mongodb-ai-search)" || return 1
  fi
  if [[ -z "${TF_VAR_agent_image_tag:-}" ]]; then
    TF_VAR_agent_image_tag="$(cd "$project_root" && compute_source_tag agent "" services/agentcore-agent)" || return 1
  fi
  export TF_VAR_search_mcp_image_tag TF_VAR_agent_image_tag
}
