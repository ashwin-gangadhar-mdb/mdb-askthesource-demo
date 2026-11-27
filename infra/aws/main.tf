data "aws_caller_identity" "current" {}

locals {
  required_tags = {
    owner      = var.owner
    keep_until = var.keep_until
    project    = var.project_slug
  }

  agentcore_tags = merge(local.required_tags, { purpose = "agentic-search-demo" })

  workload_identity_directory_arn = "arn:aws:bedrock-agentcore:${var.aws_region}:${var.expected_account_id}:workload-identity-directory/default"
  token_vault_arn                 = "arn:aws:bedrock-agentcore:${var.aws_region}:${var.expected_account_id}:token-vault/default"

  use_cognito_auth        = var.enable_agentcore && var.enable_cognito_auth
  mcp_oauth_issuer        = local.use_cognito_auth ? "https://cognito-idp.${var.aws_region}.amazonaws.com/${aws_cognito_user_pool.ask_source[0].id}/.well-known/openid-configuration" : var.mcp_oidc_discovery_url
  mcp_oauth_client_id     = local.use_cognito_auth ? aws_cognito_user_pool_client.mcp[0].id : var.mcp_oauth_client_id
  mcp_oauth_client_secret = local.use_cognito_auth ? aws_cognito_user_pool_client.mcp[0].client_secret : var.mcp_oauth_client_secret
  user_jwt_issuer         = local.use_cognito_auth ? "https://cognito-idp.${var.aws_region}.amazonaws.com/${aws_cognito_user_pool.ask_source[0].id}" : var.jwt_issuer_url
  user_jwt_audience       = local.use_cognito_auth ? aws_cognito_user_pool_client.web[0].id : var.jwt_audience
  atlas_secret_arn        = var.create_atlas_uri_secret ? aws_secretsmanager_secret.atlas_uri[0].arn : var.atlas_uri_secret_arn
}

data "aws_availability_zones" "available" {
  state = "available"
}

resource "terraform_data" "account_guard" {
  input = data.aws_caller_identity.current.account_id

  lifecycle {
    precondition {
      condition     = data.aws_caller_identity.current.account_id == var.expected_account_id
      error_message = "The active AWS identity does not match expected_account_id. Refusing to manage resources in the wrong account."
    }
  }
}

# AgentCore runs in private subnets. Its NAT EIP is available for a manually
# managed Atlas network access list.
resource "aws_vpc" "agentcore" {
  count                = var.enable_agentcore ? 1 : 0
  cidr_block           = var.vpc_cidr
  enable_dns_support   = true
  enable_dns_hostnames = true
  tags                 = merge(local.agentcore_tags, { Name = "${var.project_slug}-agentcore-vpc" })
  depends_on           = [terraform_data.account_guard]
}

resource "aws_internet_gateway" "agentcore" {
  count  = var.enable_agentcore ? 1 : 0
  vpc_id = aws_vpc.agentcore[0].id
  tags   = merge(local.agentcore_tags, { Name = "${var.project_slug}-agentcore-igw" })
}

resource "aws_subnet" "agentcore_public" {
  count                   = var.enable_agentcore ? 2 : 0
  vpc_id                  = aws_vpc.agentcore[0].id
  cidr_block              = cidrsubnet(var.vpc_cidr, 8, count.index)
  availability_zone       = data.aws_availability_zones.available.names[count.index]
  map_public_ip_on_launch = true
  tags                    = merge(local.agentcore_tags, { Name = "${var.project_slug}-agentcore-public-${count.index + 1}" })
}

resource "aws_subnet" "agentcore_private" {
  count             = var.enable_agentcore ? 2 : 0
  vpc_id            = aws_vpc.agentcore[0].id
  cidr_block        = cidrsubnet(var.vpc_cidr, 8, count.index + 10)
  availability_zone = data.aws_availability_zones.available.names[count.index]
  tags              = merge(local.agentcore_tags, { Name = "${var.project_slug}-agentcore-private-${count.index + 1}" })
}

resource "aws_route_table" "agentcore_public" {
  count  = var.enable_agentcore ? 1 : 0
  vpc_id = aws_vpc.agentcore[0].id
  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.agentcore[0].id
  }
  tags = merge(local.agentcore_tags, { Name = "${var.project_slug}-agentcore-public" })
}

resource "aws_route_table_association" "agentcore_public" {
  count          = var.enable_agentcore ? 2 : 0
  subnet_id      = aws_subnet.agentcore_public[count.index].id
  route_table_id = aws_route_table.agentcore_public[0].id
}

resource "aws_eip" "agentcore_nat" {
  count      = var.enable_agentcore ? 1 : 0
  domain     = "vpc"
  tags       = merge(local.agentcore_tags, { Name = "${var.project_slug}-agentcore-nat-eip" })
  depends_on = [aws_internet_gateway.agentcore]
}

resource "aws_nat_gateway" "agentcore" {
  count         = var.enable_agentcore ? 1 : 0
  allocation_id = aws_eip.agentcore_nat[0].id
  subnet_id     = aws_subnet.agentcore_public[0].id
  tags          = merge(local.agentcore_tags, { Name = "${var.project_slug}-agentcore-nat" })
  depends_on    = [aws_internet_gateway.agentcore]
}

resource "aws_route_table" "agentcore_private" {
  count  = var.enable_agentcore ? 1 : 0
  vpc_id = aws_vpc.agentcore[0].id
  route {
    cidr_block     = "0.0.0.0/0"
    nat_gateway_id = aws_nat_gateway.agentcore[0].id
  }
  tags = merge(local.agentcore_tags, { Name = "${var.project_slug}-agentcore-private" })
}

resource "aws_route_table_association" "agentcore_private" {
  count          = var.enable_agentcore ? 2 : 0
  subnet_id      = aws_subnet.agentcore_private[count.index].id
  route_table_id = aws_route_table.agentcore_private[0].id
}

resource "aws_security_group" "agentcore" {
  count       = var.enable_agentcore ? 1 : 0
  name        = "${var.project_slug}-agentcore-egress"
  description = "AgentCore outbound HTTPS and Atlas MongoDB; no inbound rules."
  vpc_id      = aws_vpc.agentcore[0].id
  egress {
    description = "HTTPS to Bedrock, AgentCore Identity, and external OAuth."
    from_port   = 443
    to_port     = 443
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }
  egress {
    description = "MongoDB Atlas wire protocol via NAT EIP allowlist."
    from_port   = 27017
    to_port     = 27017
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }
  tags       = merge(local.agentcore_tags, { Name = "${var.project_slug}-agentcore-egress" })
  depends_on = [terraform_data.account_guard]
}

resource "aws_secretsmanager_secret" "atlas_uri" {
  count                   = var.enable_agentcore && var.create_atlas_uri_secret ? 1 : 0
  name                    = "${var.project_slug}/atlas-uri"
  description             = "Atlas connection URI for the Ask the Source SearchaaS runtime."
  recovery_window_in_days = 7
  tags                    = merge(local.agentcore_tags, { Name = "${var.project_slug}-atlas-uri" })
  depends_on              = [terraform_data.account_guard]
}

resource "aws_secretsmanager_secret_version" "atlas_uri" {
  count                    = var.enable_agentcore && var.create_atlas_uri_secret ? 1 : 0
  secret_id                = aws_secretsmanager_secret.atlas_uri[0].id
  secret_string_wo         = jsonencode({ uri = var.atlas_uri })
  secret_string_wo_version = var.atlas_uri_secret_version
}

removed {
  from = mongodbatlas_project_ip_access_list.agentcore_nat
  lifecycle {
    destroy = false
  }
}

removed {
  from = mongodbatlas_search_index.text_vector
  lifecycle {
    destroy = false
  }
}

removed {
  from = mongodbatlas_search_index.fulltext
  lifecycle {
    destroy = false
  }
}

resource "aws_ecr_repository" "search_mcp" {
  name                 = "${var.project_slug}-search-mcp"
  image_tag_mutability = "IMMUTABLE"
  force_delete         = true
  image_scanning_configuration { scan_on_push = true }
  tags       = merge(local.required_tags, { Name = "${var.project_slug}-search-mcp" })
  depends_on = [terraform_data.account_guard]
}

resource "aws_ecr_repository" "agent" {
  name                 = "${var.project_slug}-agent"
  image_tag_mutability = "IMMUTABLE"
  force_delete         = true
  image_scanning_configuration { scan_on_push = true }
  tags       = merge(local.required_tags, { Name = "${var.project_slug}-agent" })
  depends_on = [terraform_data.account_guard]
}

resource "aws_ecr_lifecycle_policy" "search_mcp" {
  repository = aws_ecr_repository.search_mcp.name
  policy = jsonencode({
    rules = [{
      rulePriority = 1
      description  = "Keep the ten newest SearchaaS images so the running and recent rollback images stay available."
      selection    = { tagStatus = "any", countType = "imageCountMoreThan", countNumber = 10 }
      action       = { type = "expire" }
    }]
  })
}

resource "aws_ecr_lifecycle_policy" "agent" {
  repository = aws_ecr_repository.agent.name
  policy = jsonencode({
    rules = [{
      rulePriority = 1
      description  = "Keep the ten newest agent images so the running and recent rollback images stay available."
      selection    = { tagStatus = "any", countType = "imageCountMoreThan", countNumber = 10 }
      action       = { type = "expire" }
    }]
  })
}

resource "aws_s3_bucket" "ui" {
  bucket        = "${var.project_slug}-${var.expected_account_id}-${var.aws_region}"
  force_destroy = false

  tags = merge(local.required_tags, {
    Name = "${var.project_slug}-static-ui"
  })

  depends_on = [terraform_data.account_guard]
}

resource "aws_s3_bucket_public_access_block" "ui" {
  bucket                  = aws_s3_bucket.ui.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_server_side_encryption_configuration" "ui" {
  bucket = aws_s3_bucket.ui.id

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

resource "aws_s3_bucket_versioning" "ui" {
  bucket = aws_s3_bucket.ui.id

  versioning_configuration {
    status = "Enabled"
  }
}

# Optional short-lived demo identity provider. Existing publisher IdPs remain supported.
resource "aws_cognito_user_pool" "ask_source" {
  count = local.use_cognito_auth ? 1 : 0
  name  = "${var.project_slug}-users"

  username_attributes      = ["email"]
  auto_verified_attributes = ["email"]
  mfa_configuration        = "OFF"

  # Accounts are provisioned by an administrator so users cannot self-select org_id.
  admin_create_user_config {
    allow_admin_create_user_only = true
  }

  account_recovery_setting {
    recovery_mechanism {
      name     = "verified_email"
      priority = 1
    }
  }

  password_policy {
    minimum_length                   = 12
    require_lowercase                = true
    require_numbers                  = true
    require_symbols                  = true
    require_uppercase                = true
    temporary_password_validity_days = 7
  }

  schema {
    name                     = "org_id"
    attribute_data_type      = "String"
    developer_only_attribute = false
    mutable                  = false
    required                 = false
    string_attribute_constraints {
      min_length = 1
      max_length = 64
    }
  }

  deletion_protection = "INACTIVE"
  tags                = merge(local.agentcore_tags, { Name = "${var.project_slug}-cognito-users" })
  depends_on          = [terraform_data.account_guard]
}

resource "aws_cognito_resource_server" "ask_source" {
  count        = local.use_cognito_auth ? 1 : 0
  identifier   = "ask-source"
  name         = "Ask the Source API"
  user_pool_id = aws_cognito_user_pool.ask_source[0].id

  scope {
    scope_name        = "search"
    scope_description = "Invoke the Ask the Source SearchaaS MCP runtime."
  }
}

resource "aws_cognito_user_pool_client" "web" {
  count        = local.use_cognito_auth ? 1 : 0
  name         = "${var.project_slug}-web"
  user_pool_id = aws_cognito_user_pool.ask_source[0].id

  generate_secret                      = false
  allowed_oauth_flows_user_pool_client = true
  allowed_oauth_flows                  = ["code"]
  allowed_oauth_scopes                 = ["openid", "email"]
  supported_identity_providers         = ["COGNITO"]
  callback_urls                        = ["${var.ui_origin}/"]
  logout_urls                          = ["${var.ui_origin}/"]
  default_redirect_uri                 = "${var.ui_origin}/"
  explicit_auth_flows                  = ["ALLOW_USER_SRP_AUTH", "ALLOW_REFRESH_TOKEN_AUTH"]
  enable_token_revocation              = true
  prevent_user_existence_errors        = "ENABLED"
  access_token_validity                = 60
  id_token_validity                    = 60
  refresh_token_validity               = 1
  token_validity_units {
    access_token  = "minutes"
    id_token      = "minutes"
    refresh_token = "days"
  }
  read_attributes  = ["email", "email_verified", "custom:org_id"]
  write_attributes = ["email"]
}

resource "aws_cognito_user_pool_client" "mcp" {
  count        = local.use_cognito_auth ? 1 : 0
  name         = "${var.project_slug}-mcp-m2m"
  user_pool_id = aws_cognito_user_pool.ask_source[0].id

  generate_secret                      = true
  allowed_oauth_flows_user_pool_client = true
  allowed_oauth_flows                  = ["client_credentials"]
  allowed_oauth_scopes                 = aws_cognito_resource_server.ask_source[0].scope_identifiers
  supported_identity_providers         = ["COGNITO"]
  prevent_user_existence_errors        = "ENABLED"
  access_token_validity                = 60
  token_validity_units {
    access_token = "minutes"
  }
}

resource "aws_cognito_user_pool_domain" "ask_source" {
  count        = local.use_cognito_auth ? 1 : 0
  domain       = var.cognito_domain_prefix
  user_pool_id = aws_cognito_user_pool.ask_source[0].id
}

data "aws_iam_policy_document" "agentcore_trust" {
  statement {
    effect  = "Allow"
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["bedrock-agentcore.amazonaws.com"]
    }
    condition {
      test     = "StringEquals"
      variable = "aws:SourceAccount"
      values   = [var.expected_account_id]
    }
    condition {
      test     = "ArnLike"
      variable = "aws:SourceArn"
      values   = ["arn:aws:bedrock-agentcore:${var.aws_region}:${var.expected_account_id}:*"]
    }
  }
}

resource "aws_iam_role" "search_mcp_runtime" {
  count              = var.enable_agentcore ? 1 : 0
  name               = "${var.project_slug}-search-mcp-runtime"
  assume_role_policy = data.aws_iam_policy_document.agentcore_trust.json
  tags               = merge(local.agentcore_tags, { Name = "${var.project_slug}-search-mcp-runtime" })
  depends_on         = [terraform_data.account_guard]
}

resource "aws_iam_role_policy" "search_mcp_runtime" {
  count = var.enable_agentcore ? 1 : 0
  name  = "${var.project_slug}-search-mcp-runtime"
  role  = aws_iam_role.search_mcp_runtime[0].id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid      = "PullSearchMcpImage"
        Effect   = "Allow"
        Action   = ["ecr:GetDownloadUrlForLayer", "ecr:BatchGetImage", "ecr:BatchCheckLayerAvailability"]
        Resource = aws_ecr_repository.search_mcp.arn
      },
      { Sid = "EcrAuth", Effect = "Allow", Action = ["ecr:GetAuthorizationToken"], Resource = "*" },
      {
        Sid      = "RuntimeLogs"
        Effect   = "Allow"
        Action   = ["logs:CreateLogGroup", "logs:CreateLogStream", "logs:PutLogEvents", "logs:DescribeLogStreams"]
        Resource = ["arn:aws:logs:${var.aws_region}:${var.expected_account_id}:log-group:/aws/bedrock-agentcore/*", "arn:aws:logs:${var.aws_region}:${var.expected_account_id}:log-group:/aws/bedrock-agentcore/*:log-stream:*"]
      },
      {
        Sid      = "InvokeConfiguredBedrockModels"
        Effect   = "Allow"
        Action   = ["bedrock:InvokeModel", "bedrock:InvokeModelWithResponseStream", "bedrock:Converse", "bedrock:ConverseStream"]
        Resource = var.bedrock_model_arns
      },
      {
        Sid      = "ReadAtlasUriSecret"
        Effect   = "Allow"
        Action   = ["secretsmanager:GetSecretValue"]
        Resource = local.atlas_secret_arn
      }
    ]
  })
}

resource "aws_iam_role" "agent_runtime" {
  count              = var.enable_agentcore ? 1 : 0
  name               = "${var.project_slug}-agent-runtime"
  assume_role_policy = data.aws_iam_policy_document.agentcore_trust.json
  tags               = merge(local.agentcore_tags, { Name = "${var.project_slug}-agent-runtime" })
  depends_on         = [terraform_data.account_guard]
}

resource "aws_bedrockagentcore_oauth2_credential_provider" "search_mcp" {
  count                      = var.enable_agentcore ? 1 : 0
  name                       = "${var.project_slug}-search-mcp"
  credential_provider_vendor = "CustomOauth2"

  oauth2_provider_config {
    custom_oauth2_provider_config {
      client_id_wo                  = local.mcp_oauth_client_id
      client_secret_wo              = local.mcp_oauth_client_secret
      client_credentials_wo_version = var.mcp_oauth_client_secret_version
      client_authentication_method  = "CLIENT_SECRET_POST"

      oauth_discovery {
        discovery_url = local.mcp_oauth_issuer
      }
    }
  }

  tags       = merge(local.agentcore_tags, { Name = "${var.project_slug}-search-mcp-oauth" })
  depends_on = [terraform_data.account_guard]
}

resource "aws_iam_role_policy" "agent_runtime" {
  count = var.enable_agentcore ? 1 : 0
  name  = "${var.project_slug}-agent-runtime"
  role  = aws_iam_role.agent_runtime[0].id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid      = "PullAgentImage"
        Effect   = "Allow"
        Action   = ["ecr:GetDownloadUrlForLayer", "ecr:BatchGetImage", "ecr:BatchCheckLayerAvailability"]
        Resource = aws_ecr_repository.agent.arn
      },
      { Sid = "EcrAuth", Effect = "Allow", Action = ["ecr:GetAuthorizationToken"], Resource = "*" },
      {
        Sid      = "RuntimeLogs"
        Effect   = "Allow"
        Action   = ["logs:CreateLogGroup", "logs:CreateLogStream", "logs:PutLogEvents", "logs:DescribeLogStreams"]
        Resource = ["arn:aws:logs:${var.aws_region}:${var.expected_account_id}:log-group:/aws/bedrock-agentcore/*", "arn:aws:logs:${var.aws_region}:${var.expected_account_id}:log-group:/aws/bedrock-agentcore/*:log-stream:*"]
      },
      {
        Sid      = "InvokeConfiguredBedrockModels"
        Effect   = "Allow"
        Action   = ["bedrock:InvokeModel", "bedrock:InvokeModelWithResponseStream", "bedrock:Converse", "bedrock:ConverseStream"]
        Resource = var.bedrock_model_arns
      }
    ]
  })
}

# Identity permissions reference the agent's workload identity, which AgentCore creates
# with the runtime, so they are attached after the runtime exists.
resource "aws_iam_role_policy" "agent_runtime_identity" {
  count = var.enable_agentcore ? 1 : 0
  name  = "${var.project_slug}-agent-runtime-identity"
  role  = aws_iam_role.agent_runtime[0].id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid    = "GetWorkloadAccessToken"
        Effect = "Allow"
        Action = ["bedrock-agentcore:GetWorkloadAccessToken", "bedrock-agentcore:GetWorkloadAccessTokenForJWT"]
        Resource = [
          local.workload_identity_directory_arn,
          aws_bedrockagentcore_agent_runtime.strands_agent[0].workload_identity_details[0].workload_identity_arn,
        ]
      },
      {
        Sid    = "GetSearchMcpOAuthToken"
        Effect = "Allow"
        Action = ["bedrock-agentcore:GetResourceOauth2Token"]
        Resource = [
          local.workload_identity_directory_arn,
          aws_bedrockagentcore_agent_runtime.strands_agent[0].workload_identity_details[0].workload_identity_arn,
          local.token_vault_arn,
          aws_bedrockagentcore_oauth2_credential_provider.search_mcp[0].credential_provider_arn,
        ]
      }
    ]
  })
}

resource "aws_bedrockagentcore_agent_runtime" "search_mcp" {
  count              = var.enable_agentcore ? 1 : 0
  agent_runtime_name = "${replace(var.project_slug, "-", "_")}_search_mcp"
  description        = "MongoDB AI Search MCP runtime for Ask the Source."
  role_arn           = aws_iam_role.search_mcp_runtime[0].arn

  agent_runtime_artifact {
    container_configuration {
      container_uri = "${aws_ecr_repository.search_mcp.repository_url}:${var.search_mcp_image_tag}"
    }
  }

  environment_variables = {
    AWS_REGION                = var.aws_region
    ATLAS_URI_SECRET_ARN      = local.atlas_secret_arn
    ATLAS_URI_SECRET_JSON_KEY = var.atlas_uri_secret_json_key
    ATLAS_DB                  = var.atlas_database
    ATLAS_COLLECTION          = var.atlas_collection
    ATLAS_VECTOR_INDEX        = var.atlas_vector_index
    ATLAS_SEARCH_INDEX        = var.atlas_search_index
    ATLAS_TEXT_KEY            = var.atlas_text_key
    ATLAS_EMBEDDING_KEY       = ""
    ATLAS_RELEVANCE_FN        = ""
    ATLAS_DIMENSIONS          = "-1"
    EMBEDDINGS_PROVIDER       = "auto"
    EMBEDDINGS_MODEL          = var.embedding_model
    PLANNER_LLM_PROVIDER      = "bedrock"
    PLANNER_MODEL             = var.search_planner_model_id
    SEARCHAAS_CONFIG          = "/app/searchaas-ask-source.yaml"
    MCP_HOST                  = "0.0.0.0"
    MCP_PORT                  = "8000"
    MCP_TRANSPORT             = "streamable-http"
  }

  authorizer_configuration {
    custom_jwt_authorizer {
      discovery_url   = local.mcp_oauth_issuer
      allowed_clients = [local.mcp_oauth_client_id]
      allowed_scopes  = var.mcp_oauth_scopes
    }
  }

  network_configuration {
    network_mode = "VPC"
    network_mode_config {
      subnets         = aws_subnet.agentcore_private[*].id
      security_groups = [aws_security_group.agentcore[0].id]
    }
  }
  protocol_configuration { server_protocol = "MCP" }
  tags = merge(local.agentcore_tags, { Name = "${var.project_slug}-search-mcp-runtime" })
  depends_on = [
    aws_iam_role_policy.search_mcp_runtime,
    aws_route_table_association.agentcore_private,
    aws_secretsmanager_secret_version.atlas_uri,
  ]
}

resource "aws_bedrockagentcore_agent_runtime" "strands_agent" {
  count              = var.enable_agentcore ? 1 : 0
  agent_runtime_name = "${replace(var.project_slug, "-", "_")}_agent"
  description        = "Strands agent grounded by the MongoDB AI Search MCP service."
  role_arn           = aws_iam_role.agent_runtime[0].arn

  agent_runtime_artifact {
    container_configuration {
      container_uri = "${aws_ecr_repository.agent.repository_url}:${var.agent_image_tag}"
    }
  }

  environment_variables = {
    AWS_REGION              = var.aws_region
    BEDROCK_MODEL_ID        = var.agent_model_id
    SEARCH_MCP_URL          = "https://bedrock-agentcore.${var.aws_region}.amazonaws.com/runtimes/${urlencode(aws_bedrockagentcore_agent_runtime.search_mcp[0].agent_runtime_arn)}/invocations?qualifier=DEFAULT"
    MCP_CREDENTIAL_PROVIDER = aws_bedrockagentcore_oauth2_credential_provider.search_mcp[0].name
    MCP_OAUTH_SCOPES        = join(" ", var.mcp_oauth_scopes)
    LOCAL_MCP_NO_AUTH       = "false"
  }

  network_configuration {
    network_mode = "VPC"
    network_mode_config {
      subnets         = aws_subnet.agentcore_private[*].id
      security_groups = [aws_security_group.agentcore[0].id]
    }
  }
  protocol_configuration { server_protocol = "HTTP" }
  tags       = merge(local.agentcore_tags, { Name = "${var.project_slug}-agent-runtime" })
  depends_on = [aws_iam_role_policy.agent_runtime, aws_route_table_association.agentcore_private]
}

data "aws_iam_policy_document" "bff_lambda_trust" {
  statement {
    effect  = "Allow"
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["lambda.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "bff_lambda" {
  count              = var.enable_agentcore ? 1 : 0
  name               = "${var.project_slug}-bff-lambda"
  assume_role_policy = data.aws_iam_policy_document.bff_lambda_trust.json
  tags               = merge(local.agentcore_tags, { Name = "${var.project_slug}-bff-lambda" })
  depends_on         = [terraform_data.account_guard]
}

resource "aws_cloudwatch_log_group" "bff_lambda" {
  count             = var.enable_agentcore ? 1 : 0
  name              = "/aws/lambda/${var.project_slug}-bff-ask"
  retention_in_days = 7
  tags              = merge(local.agentcore_tags, { Name = "${var.project_slug}-bff-ask-logs" })
  depends_on        = [terraform_data.account_guard]
}

resource "aws_iam_role_policy" "bff_lambda" {
  count = var.enable_agentcore ? 1 : 0
  name  = "${var.project_slug}-bff-lambda"
  role  = aws_iam_role.bff_lambda[0].id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid      = "WriteBffLogs"
        Effect   = "Allow"
        Action   = ["logs:CreateLogStream", "logs:PutLogEvents"]
        Resource = "${aws_cloudwatch_log_group.bff_lambda[0].arn}:*"
      },
      {
        Sid      = "InvokeStrandsAgentRuntime"
        Effect   = "Allow"
        Action   = ["bedrock-agentcore:InvokeAgentRuntime"]
        Resource = aws_bedrockagentcore_agent_runtime.strands_agent[0].agent_runtime_arn
      }
    ]
  })
}

resource "aws_lambda_function" "bff_ask" {
  count            = var.enable_agentcore ? 1 : 0
  function_name    = "${var.project_slug}-bff-ask"
  role             = aws_iam_role.bff_lambda[0].arn
  runtime          = "nodejs22.x"
  handler          = "bff.handler"
  filename         = "${path.module}/lambda/dist/bff.zip"
  source_code_hash = filebase64sha256("${path.module}/lambda/dist/bff.zip")
  timeout          = 29
  memory_size      = 512

  environment {
    variables = {
      AGENTCORE_AGENT_ARN = aws_bedrockagentcore_agent_runtime.strands_agent[0].agent_runtime_arn
      ORG_CLAIM_NAME      = var.org_claim_name
      UI_ORIGIN           = var.ui_origin
    }
  }

  tags       = merge(local.agentcore_tags, { Name = "${var.project_slug}-bff-ask" })
  depends_on = [aws_cloudwatch_log_group.bff_lambda, aws_iam_role_policy.bff_lambda, aws_iam_role_policy.agent_runtime_identity]
}

resource "aws_apigatewayv2_api" "bff" {
  count         = var.enable_agentcore ? 1 : 0
  name          = "${var.project_slug}-bff"
  protocol_type = "HTTP"

  cors_configuration {
    allow_origins = [var.ui_origin]
    allow_methods = ["GET", "POST", "OPTIONS"]
    allow_headers = ["authorization", "content-type"]
    max_age       = 300
  }

  tags       = merge(local.agentcore_tags, { Name = "${var.project_slug}-bff-api" })
  depends_on = [terraform_data.account_guard]
}

resource "aws_apigatewayv2_authorizer" "user_jwt" {
  count            = var.enable_agentcore ? 1 : 0
  api_id           = aws_apigatewayv2_api.bff[0].id
  name             = "${var.project_slug}-user-jwt"
  authorizer_type  = "JWT"
  identity_sources = ["$request.header.Authorization"]

  jwt_configuration {
    audience = [local.user_jwt_audience]
    issuer   = local.user_jwt_issuer
  }
}

resource "aws_apigatewayv2_integration" "bff_lambda" {
  count                  = var.enable_agentcore ? 1 : 0
  api_id                 = aws_apigatewayv2_api.bff[0].id
  integration_type       = "AWS_PROXY"
  integration_uri        = aws_lambda_function.bff_ask[0].invoke_arn
  integration_method     = "POST"
  payload_format_version = "2.0"
}

resource "aws_apigatewayv2_route" "ask" {
  count              = var.enable_agentcore ? 1 : 0
  api_id             = aws_apigatewayv2_api.bff[0].id
  route_key          = "POST /api/ask"
  target             = "integrations/${aws_apigatewayv2_integration.bff_lambda[0].id}"
  authorization_type = "JWT"
  authorizer_id      = aws_apigatewayv2_authorizer.user_jwt[0].id
}

resource "aws_apigatewayv2_route" "organizations" {
  count              = var.enable_agentcore ? 1 : 0
  api_id             = aws_apigatewayv2_api.bff[0].id
  route_key          = "GET /api/organizations"
  target             = "integrations/${aws_apigatewayv2_integration.bff_lambda[0].id}"
  authorization_type = "JWT"
  authorizer_id      = aws_apigatewayv2_authorizer.user_jwt[0].id
}

resource "aws_apigatewayv2_route" "assets" {
  count              = var.enable_agentcore ? 1 : 0
  api_id             = aws_apigatewayv2_api.bff[0].id
  route_key          = "GET /api/assets"
  target             = "integrations/${aws_apigatewayv2_integration.bff_lambda[0].id}"
  authorization_type = "JWT"
  authorizer_id      = aws_apigatewayv2_authorizer.user_jwt[0].id
}

resource "aws_lambda_permission" "api_gateway" {
  count         = var.enable_agentcore ? 1 : 0
  statement_id  = "AllowAskSourceHttpApi"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.bff_ask[0].function_name
  principal     = "apigateway.amazonaws.com"
  source_arn    = "${aws_apigatewayv2_api.bff[0].execution_arn}/*/*/api/*"
}

resource "aws_apigatewayv2_stage" "default" {
  count       = var.enable_agentcore ? 1 : 0
  api_id      = aws_apigatewayv2_api.bff[0].id
  name        = "$default"
  auto_deploy = true
  tags        = merge(local.agentcore_tags, { Name = "${var.project_slug}-bff-stage" })
}

resource "aws_cloudfront_origin_access_control" "ui" {
  count                             = var.enable_agentcore ? 1 : 0
  name                              = "${var.project_slug}-ui-oac"
  description                       = "Private S3 origin for Ask the Source quickstart UI."
  origin_access_control_origin_type = "s3"
  signing_behavior                  = "always"
  signing_protocol                  = "sigv4"
}

resource "aws_cloudfront_distribution" "ui" {
  count               = var.enable_agentcore ? 1 : 0
  enabled             = true
  is_ipv6_enabled     = true
  default_root_object = "index.html"
  price_class         = "PriceClass_100"
  comment             = "${var.project_slug} one-click quickstart"

  origin {
    domain_name              = aws_s3_bucket.ui.bucket_regional_domain_name
    origin_id                = "${var.project_slug}-private-ui"
    origin_access_control_id = aws_cloudfront_origin_access_control.ui[0].id
  }

  origin {
    domain_name = replace(aws_apigatewayv2_api.bff[0].api_endpoint, "https://", "")
    origin_id   = "${var.project_slug}-bff-api"
    custom_origin_config {
      http_port              = 80
      https_port             = 443
      origin_protocol_policy = "https-only"
      origin_ssl_protocols   = ["TLSv1.2"]
    }
  }

  default_cache_behavior {
    target_origin_id       = "${var.project_slug}-private-ui"
    viewer_protocol_policy = "redirect-to-https"
    allowed_methods        = ["GET", "HEAD", "OPTIONS"]
    cached_methods         = ["GET", "HEAD", "OPTIONS"]
    compress               = true
    cache_policy_id        = "658327ea-f89d-4fab-a63d-7e88639e58f6" # Managed-CachingOptimized
  }

  ordered_cache_behavior {
    path_pattern             = "/api/*"
    target_origin_id         = "${var.project_slug}-bff-api"
    viewer_protocol_policy   = "https-only"
    allowed_methods          = ["DELETE", "GET", "HEAD", "OPTIONS", "PATCH", "POST", "PUT"]
    cached_methods           = ["GET", "HEAD", "OPTIONS"]
    compress                 = true
    cache_policy_id          = "4135ea2d-6df8-44a3-9df3-4b5a84be39ad" # Managed-CachingDisabled
    origin_request_policy_id = "b689b0a8-53d0-40ab-baf2-68738e2966ac" # AllViewerExceptHostHeader
  }

  restrictions {
    geo_restriction { restriction_type = "none" }
  }

  viewer_certificate {
    cloudfront_default_certificate = true
  }

  tags       = merge(local.agentcore_tags, { Name = "${var.project_slug}-ui-cdn" })
  depends_on = [aws_apigatewayv2_stage.default]
}

resource "aws_s3_bucket_policy" "ui_cloudfront" {
  count  = var.enable_agentcore ? 1 : 0
  bucket = aws_s3_bucket.ui.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Sid       = "AllowCloudFrontOACRead"
      Effect    = "Allow"
      Principal = { Service = "cloudfront.amazonaws.com" }
      Action    = ["s3:GetObject"]
      Resource  = "${aws_s3_bucket.ui.arn}/*"
      Condition = { StringEquals = { "AWS:SourceArn" = aws_cloudfront_distribution.ui[0].arn } }
    }]
  })
}
