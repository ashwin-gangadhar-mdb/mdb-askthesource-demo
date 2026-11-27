output "aws_account_id" {
  description = "Verified AWS account ID used by this Terraform state."
  value       = data.aws_caller_identity.current.account_id
}

output "static_ui_bucket" {
  description = "Private, encrypted S3 bucket reserved for the static UI origin."
  value       = aws_s3_bucket.ui.bucket
}

output "agentcore_nat_egress_ip" {
  description = "Stable NAT egress IP for a manually managed Atlas Network Access list."
  value       = var.enable_agentcore ? aws_eip.agentcore_nat[0].public_ip : null
}

output "quickstart_ui_url" {
  description = "CloudFront URL for the deployed quickstart UI."
  value       = var.enable_agentcore ? "https://${aws_cloudfront_distribution.ui[0].domain_name}" : null
}

output "quickstart_cloudfront_distribution_id" {
  description = "CloudFront distribution ID for UI asset invalidation."
  value       = var.enable_agentcore ? aws_cloudfront_distribution.ui[0].id : null
}

output "atlas_uri_secret_arn" {
  description = "Secrets Manager ARN used by SearchaaS; secret content is write-only."
  value       = var.enable_agentcore ? local.atlas_secret_arn : null
}

output "resource_expiration" {
  description = "The required TS Team keep_until date."
  value       = var.keep_until
}

output "search_mcp_runtime_arn" {
  description = "AgentCore MCP runtime ARN; null until enable_agentcore=true is applied."
  value       = var.enable_agentcore ? aws_bedrockagentcore_agent_runtime.search_mcp[0].agent_runtime_arn : null
}

output "search_mcp_invocation_url" {
  description = "OAuth-protected MCP invocation URL for the SearchaaS AgentCore runtime."
  value       = var.enable_agentcore ? "https://bedrock-agentcore.${var.aws_region}.amazonaws.com/runtimes/${urlencode(aws_bedrockagentcore_agent_runtime.search_mcp[0].agent_runtime_arn)}/invocations?qualifier=DEFAULT" : null
}

output "strands_agent_runtime_arn" {
  description = "AgentCore Strands runtime ARN; invoke only from the authenticated BFF or an authorized operator."
  value       = var.enable_agentcore ? aws_bedrockagentcore_agent_runtime.strands_agent[0].agent_runtime_arn : null
}

output "ecr_image_repositories" {
  description = "ECR repositories populated by build-agentcore-images.sh."
  value = {
    search_mcp = aws_ecr_repository.search_mcp.repository_url
    agent      = aws_ecr_repository.agent.repository_url
  }
}

output "search_mcp_oauth_provider_name" {
  description = "AgentCore Identity M2M provider used by the Strands agent to fetch OAuth tokens."
  value       = var.enable_agentcore ? aws_bedrockagentcore_oauth2_credential_provider.search_mcp[0].name : null
}

output "strands_agent_invocation_url" {
  description = "AgentCore HTTP invocation URL. Invoke through an authenticated BFF in production."
  value       = var.enable_agentcore ? "https://bedrock-agentcore.${var.aws_region}.amazonaws.com/runtimes/${urlencode(aws_bedrockagentcore_agent_runtime.strands_agent[0].agent_runtime_arn)}/invocations?qualifier=DEFAULT" : null
}

output "bff_api_url" {
  description = "JWT-protected API Gateway URL for the Ask the Source BFF."
  value       = var.enable_agentcore ? aws_apigatewayv2_api.bff[0].api_endpoint : null
}

output "cognito_user_pool_id" {
  description = "Cognito user pool ID when enable_cognito_auth is enabled."
  value       = var.enable_agentcore && var.enable_cognito_auth ? aws_cognito_user_pool.ask_source[0].id : null
}

output "cognito_user_issuer" {
  description = "JWT issuer used by the API Gateway authorizer and quickstart Cognito client."
  value       = var.enable_agentcore && var.enable_cognito_auth ? local.user_jwt_issuer : null
}

output "cognito_web_client_id" {
  description = "Public OAuth client ID for the browser authorization-code + PKCE flow."
  value       = var.enable_agentcore && var.enable_cognito_auth ? aws_cognito_user_pool_client.web[0].id : null
}

output "cognito_mcp_client_id" {
  description = "M2M OAuth client ID used by AgentCore Identity to call the SearchaaS MCP runtime."
  value       = var.enable_agentcore && var.enable_cognito_auth ? aws_cognito_user_pool_client.mcp[0].id : null
}

output "cognito_login_domain" {
  description = "Cognito hosted-login domain used by the quickstart UI's PKCE flow."
  value       = var.enable_agentcore && var.enable_cognito_auth ? "https://${var.cognito_domain_prefix}.auth.${var.aws_region}.amazoncognito.com" : null
}

output "cognito_mcp_client_secret_state_warning" {
  description = "Warning: Cognito generates an M2M app-client secret and Terraform AWS provider stores its computed value in state. Protect state as a secret."
  value       = var.enable_agentcore && var.enable_cognito_auth ? "Cognito M2M client secret is present in Terraform state; restrict and encrypt state storage." : null
}
