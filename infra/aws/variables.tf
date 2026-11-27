variable "aws_region" {
  description = "AWS region for the short-lived demo resources. Select an approved region for the target TS Team account."
  type        = string
}

variable "expected_account_id" {
  description = "12-digit AWS account ID guard. Terraform refuses to plan against a different caller account."
  type        = string

  validation {
    condition     = can(regex("^[0-9]{12}$", var.expected_account_id))
    error_message = "expected_account_id must be a 12-digit AWS account ID."
  }
}

variable "owner" {
  description = "TS Team owner tag. Must be lowercase first.last, e.g. ashwin.gangadhar."
  type        = string

  validation {
    condition     = can(regex("^[a-z0-9]+[.][a-z0-9]+$", var.owner))
    error_message = "TS Team owner must be lowercase first.last (no email suffix)."
  }
}

variable "keep_until" {
  description = "Required TS Team expiry tag in YYYY-MM-DD format; no more than 30 days from plan/apply."
  type        = string

  validation {
    condition = var.destroying || (
      can(regex("^[0-9]{4}-[0-9]{2}-[0-9]{2}$", var.keep_until)) &&
      timecmp("${var.keep_until}T23:59:59Z", timestamp()) >= 0 &&
      timecmp("${var.keep_until}T00:00:00Z", timeadd(timestamp(), "720h")) <= 0
    )
    error_message = "keep_until must be a valid YYYY-MM-DD date from today through the next 30 days."
  }
}

variable "destroying" {
  description = "Internal destroy-script switch; permits cleanup after keep_until has expired."
  type        = bool
  default     = false
}

variable "project_slug" {
  description = "Short lowercase prefix for resource names."
  type        = string
  default     = "ask-the-source"

  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{2,30}$", var.project_slug))
    error_message = "project_slug must be 3-31 lowercase letters, numbers, or hyphens and start with a letter."
  }
}

variable "enable_agentcore" {
  description = "Create the SearchaaS MCP and Strands AgentCore runtimes after their ECR images are pushed."
  type        = bool
  default     = false
}

variable "enable_cognito_auth" {
  description = "Provision an admin-managed Cognito user pool, browser code-flow client, and MCP client-credentials client instead of using an existing OIDC provider."
  type        = bool
  default     = false
}

variable "atlas_uri" {
  description = "Existing Atlas MongoDB URI for temporary index bootstrap and runtime secret creation. Supply via ATLAS_URI in .env; marked ephemeral so it is not saved in Terraform plans/state."
  type        = string
  sensitive   = true
  ephemeral   = true
  default     = ""

  validation {
    condition     = !var.create_atlas_uri_secret || var.destroying || can(regex("^mongodb(\\+srv)?://.+", var.atlas_uri))
    error_message = "Set ATLAS_URI in the ignored root .env when create_atlas_uri_secret is true."
  }
}

variable "atlas_uri_secret_version" {
  description = "Increment when rotating an Atlas URI managed by this Terraform stack."
  type        = number
  default     = 1
}

variable "create_atlas_uri_secret" {
  description = "Create an AWS Secrets Manager secret for the supplied ephemeral Atlas URI."
  type        = bool
  default     = false
}

variable "vpc_cidr" {
  description = "CIDR for the dedicated AgentCore egress VPC."
  type        = string
  default     = "10.78.0.0/16"
}

variable "cognito_domain_prefix" {
  description = "Globally unique Cognito hosted-login domain prefix. Required when enable_cognito_auth is true."
  type        = string
  default     = ""

  validation {
    condition     = !var.enable_agentcore || !var.enable_cognito_auth || var.destroying || can(regex("^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?$", var.cognito_domain_prefix))
    error_message = "Set cognito_domain_prefix to a valid, globally unique lowercase hosted-login prefix."
  }
}

variable "search_mcp_image_tag" {
  description = "Immutable SearchaaS MCP image tag. infra/aws/image-tags.sh derives it from the image's source content."
  type        = string
  default     = ""

  validation {
    condition     = !var.enable_agentcore || var.destroying || can(regex("^[A-Za-z0-9][A-Za-z0-9._-]{0,127}$", var.search_mcp_image_tag))
    error_message = "Set search_mcp_image_tag (deploy-agentcore.sh computes it) before enabling AgentCore."
  }
}

variable "agent_image_tag" {
  description = "Immutable Strands agent image tag. infra/aws/image-tags.sh derives it from the image's source content."
  type        = string
  default     = ""

  validation {
    condition     = !var.enable_agentcore || var.destroying || can(regex("^[A-Za-z0-9][A-Za-z0-9._-]{0,127}$", var.agent_image_tag))
    error_message = "Set agent_image_tag (deploy-agentcore.sh computes it) before enabling AgentCore."
  }
}

variable "atlas_uri_secret_arn" {
  description = "Existing Secrets Manager ARN containing Atlas URI under JSON key `uri` (or ATLAS_URI_SECRET_JSON_KEY)."
  type        = string
  default     = ""

  validation {
    condition     = !var.enable_agentcore || var.create_atlas_uri_secret || var.destroying || can(regex("^arn:[^:]+:secretsmanager:[^:]+:[0-9]{12}:secret:", var.atlas_uri_secret_arn))
    error_message = "Provide an Atlas URI secret ARN or enable create_atlas_uri_secret and supply ATLAS_URI."
  }
}

variable "atlas_uri_secret_json_key" {
  description = "JSON key containing the MongoDB URI in the referenced secret."
  type        = string
  default     = "uri"
}

variable "atlas_database" {
  description = "Atlas database containing digital_asset_odv."
  type        = string
  default     = "publisher"
}

variable "atlas_collection" {
  description = "Already populated and indexed operational data view collection."
  type        = string
  default     = "digital_asset_odv"
}

variable "atlas_vector_index" {
  description = "Existing Atlas Vector Search autoEmbed index name."
  type        = string
  default     = "ask_source_text_autoembed_quickstart"

  validation {
    condition     = !var.enable_agentcore || var.destroying || length(var.atlas_vector_index) > 0
    error_message = "Set atlas_vector_index before enabling AgentCore."
  }
}

variable "atlas_search_index" {
  description = "Atlas Search full-text index name."
  type        = string
  default     = "ask_source_fulltext_quickstart"
}

variable "atlas_text_key" {
  description = "ODV text field indexed by the AI Search repository."
  type        = string
  default     = "text"
}

variable "embedding_model" {
  description = "Model name used by the Atlas autoEmbed index. Must match the existing index definition."
  type        = string
  default     = "voyage-4-lite"
}

variable "search_planner_model_id" {
  description = "Bedrock model ID used by SearchaaS query understanding and planning."
  type        = string
  default     = ""

  validation {
    condition     = !var.enable_agentcore || var.destroying || length(var.search_planner_model_id) > 0
    error_message = "Set search_planner_model_id to an approved Bedrock model before enabling AgentCore."
  }
}

variable "agent_model_id" {
  description = "Bedrock model ID used by the Strands AgentCore agent."
  type        = string
  default     = ""

  validation {
    condition     = !var.enable_agentcore || var.destroying || length(var.agent_model_id) > 0
    error_message = "Set agent_model_id to an approved Bedrock model before enabling AgentCore."
  }
}

variable "bedrock_model_arns" {
  description = "Approved Bedrock model/inference-profile ARNs granted to the MCP and agent runtime roles."
  type        = list(string)
  default     = []

  validation {
    condition     = !var.enable_agentcore || var.destroying || length(var.bedrock_model_arns) > 0
    error_message = "Provide the exact approved Bedrock model ARNs for least-privilege InvokeModel access."
  }
}

variable "mcp_oidc_discovery_url" {
  description = "OIDC discovery URL for the issuer that issues the MCP machine-to-machine JWT."
  type        = string
  default     = ""

  validation {
    condition     = !var.enable_agentcore || var.enable_cognito_auth || var.destroying || can(regex("^https://.+/[.]well-known/openid-configuration$", var.mcp_oidc_discovery_url))
    error_message = "Set mcp_oidc_discovery_url to the approved HTTPS OIDC discovery URL."
  }
}

variable "mcp_oauth_client_id" {
  description = "Existing OAuth M2M client ID allowed by the SearchaaS MCP Runtime authorizer."
  type        = string
  default     = ""

  validation {
    condition     = !var.enable_agentcore || var.enable_cognito_auth || var.destroying || length(var.mcp_oauth_client_id) > 0
    error_message = "Set mcp_oauth_client_id for the MCP server JWT authorizer and AgentCore Identity provider."
  }
}

variable "mcp_oauth_client_secret" {
  description = "M2M OAuth client secret. Passed only through Terraform's write-only field; never place it in tfvars or commit it."
  type        = string
  sensitive   = true
  default     = ""

  validation {
    condition     = !var.enable_agentcore || var.enable_cognito_auth || var.destroying || length(var.mcp_oauth_client_secret) > 0
    error_message = "Provide mcp_oauth_client_secret through a secure TF_VAR environment injection before enabling AgentCore."
  }
}

variable "mcp_oauth_client_secret_version" {
  description = "Increment after rotating the OAuth client secret."
  type        = number
  default     = 1
}

variable "mcp_oauth_scopes" {
  description = "OAuth scope required to invoke the SearchaaS MCP Runtime."
  type        = list(string)
  default     = ["ask-source/search"]
}

variable "jwt_issuer_url" {
  description = "HTTPS issuer URL for the user JWT validated by API Gateway before the BFF Lambda runs."
  type        = string
  default     = ""

  validation {
    condition     = !var.enable_agentcore || var.enable_cognito_auth || var.destroying || can(regex("^https://", var.jwt_issuer_url))
    error_message = "Set jwt_issuer_url to the approved HTTPS identity-provider issuer."
  }
}

variable "jwt_audience" {
  description = "Audience value expected in the user JWT validated by API Gateway."
  type        = string
  default     = ""

  validation {
    condition     = !var.enable_agentcore || var.enable_cognito_auth || var.destroying || length(var.jwt_audience) > 0
    error_message = "Set jwt_audience to the expected value in the authenticated user token."
  }
}

variable "org_claim_name" {
  description = "Verified JWT claim containing the publisher org_id."
  type        = string
  default     = "org_id"
}

variable "ui_origin" {
  description = "HTTPS origin allowed by API Gateway CORS, e.g. the CloudFront or publisher UI origin."
  type        = string
  default     = ""

  validation {
    condition     = !var.enable_agentcore || var.destroying || can(regex("^https://", var.ui_origin))
    error_message = "Set ui_origin to the HTTPS origin hosting the authenticated Ask the Source UI."
  }
}
