#!/usr/bin/env bash
# Load simple KEY=value .env entries without eval, command substitution, or expansion.
# Existing non-empty process environment values take precedence over .env.

load_project_env() {
  local env_file="${1:-.env}"
  local line key value first last

  [[ -f "$env_file" ]] || return 0

  while IFS= read -r line || [[ -n "$line" ]]; do
    line="${line%$'\r'}"
    [[ "$line" =~ ^[[:space:]]*$ ]] && continue
    [[ "$line" =~ ^[[:space:]]*# ]] && continue
    if [[ "$line" != *=* ]]; then
      echo "Invalid .env entry (expected KEY=value) in $env_file." >&2
      return 1
    fi

    key="${line%%=*}"
    value="${line#*=}"
    if [[ ! "$key" =~ ^[A-Za-z_][A-Za-z0-9_]*$ ]]; then
      echo "Invalid environment variable name in $env_file." >&2
      return 1
    fi

    if [[ -n "${!key:-}" ]]; then
      continue
    fi

    if (( ${#value} >= 2 )); then
      first="${value:0:1}"
      last="${value: -1}"
      if [[ ( "$first" == "'" || "$first" == '"' ) && "$first" == "$last" ]]; then
        value="${value:1:${#value}-2}"
      fi
    fi
    # Blank placeholders mean "not configured"; leave them unset so defaults apply.
    [[ -z "$value" ]] && continue
    export "$key=$value"
  done < "$env_file"
}
