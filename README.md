# Ask the Source — AWS + MongoDB Atlas Quickstart

This repository is a cloud quickstart for deploying MongoDB AI Search as an MCP service on Amazon Bedrock AgentCore, a Strands agent runtime, and a JWT-protected API/UI. A single command prepares an **existing MongoDB Atlas project and cluster**, then deploys the AWS resources and publishes the UI.

The local Compose demo, mock workers, and local API runtime have intentionally been removed. This quickstart is for a real AWS/Atlas deployment, not a local simulation.

## What the one-click deployment provisions

- A tagged AWS foundation and immutable ECR image repositories.
- A private AgentCore VPC with NAT egress and a stable Elastic IP. Manage Atlas network access separately.
- Tenant/asset indexes, an Atlas Vector Search AutoEmbed index, and an Atlas Search full-text index on the existing ODV, created through the MongoDB driver.
- A Secrets Manager secret for the Atlas URI (the URI is passed to Terraform as an ephemeral/write-only value).
- SearchaaS MCP and Strands AgentCore runtimes, AgentCore Identity M2M OAuth, Cognito user pool/clients, JWT API Gateway + BFF Lambda.
- Private S3 UI hosting through CloudFront, Cognito PKCE sign-in, and API routing through the same CloudFront origin.

This is the **read/search quickstart** over an existing Atlas project and cluster. By default it creates a separate `ask_source_quickstart.digital_asset_odv` database/collection and inserts clearly marked synthetic records so the search path is immediately testable. It does not create an Atlas cluster or implement the diagram's S3 asset-intake, Step Functions enrichment, Kinesis consumers, or Atlas Stream Processing write path.

## Architecture

### Read and search path

![Ask the Source read and search architecture](ask-the-source-agentic-rag-architecture.png)

The deployed quickstart serves the UI from private S3 through CloudFront. Ask and chat requests pass through API Gateway to the BFF Lambda, which authenticates the user and supplies trusted `org_id` context to the AgentCore-hosted Strands agent. The agent calls MongoDB AI Search through MCP. Text retrieval uses vector and full-text search against the existing `digital_asset_odv`; Bedrock returns a grounded answer with source citations.

The diagram also shows a Titan image-vector query path and optional reciprocal rank fusion (RRF). These are target architecture paths, not part of this quickstart: image searches currently use text descriptions and metadata.

### Asset intake and indexing target

![Ask the Source asset intake and indexing architecture](ask-the-source-intake-architecture.drawio.png)

The target write path accepts uploads through presigned S3 URLs, records intake jobs, and routes events through Kinesis to per-asset Step Functions enrichment workflows. Enriched records flow through Atlas Stream Processing into the shared `digital_asset_odv`, where text, image-vector, and full-text indexes support retrieval.

This write path is **not deployed by this quickstart**. The quickstart searches an ODV populated by an existing ingestion system or the optional illustrative sample records; it does not provision the intake Lambda, enrichment workflows, Kinesis consumers, or Atlas Stream Processing. The UI's **Add an asset** section is a browser-only simulation of this flow.

## Prerequisites

1. **MongoDB Atlas:** an existing project and cluster with a public connection endpoint and AutoEmbed support, plus a MongoDB database user with `readWrite` on the target database. The quickstart needs Search-index creation privileges even when sample seeding is disabled. Atlas clusters restricted to private endpoints/VPC peering are not supported by this NAT quickstart.
2. **Atlas Network Access:** allow the workstation running the quickstart and the AgentCore NAT egress IP yourself. The NAT IP is printed after deployment and available through `terraform output -raw agentcore_nat_egress_ip`. The quickstart does not change the Atlas access list or require Atlas Administration API credentials. Allowing `0.0.0.0/0` exposes the database endpoint to all IPv4 addresses; prefer narrowly scoped IPs and use broad access only temporarily.
3. **Approved AWS:** a TS Team AWS account/region, MANA access including IAM role and service-linked-role creation entitlement, and an AWS CLI SSO/profile. The active account must match the ID in `.env`.
4. **Bedrock:** access enabled for the chosen SearchaaS planner and Strands model. Provide their exact model/inference-profile ARNs.
5. **Tools:** Terraform 1.11+, AWS CLI, Docker with Buildx, Node.js 20+, and npm.

This stack creates a NAT Gateway and AgentCore resources that incur charges. Use an AWS expiry date within 30 days, review both Terraform plans, and destroy the stack after the demo. This is a short-lived single-owner quickstart, not production guidance.

## Configure once

From the repository root:

```bash
cp .env.example .env
chmod 600 .env
```

Fill in the values below in `.env`:

### AWS identity and expiry

```dotenv
AWS_PROFILE=your-approved-ts-team-profile
TF_VAR_aws_region=approved-region
TF_VAR_expected_account_id=123456789012
TF_VAR_owner=first.last
TF_VAR_keep_until=YYYY-MM-DD
```

`keep_until` must be today through at most 30 days ahead. Check the active AWS identity before continuing:

```bash
aws sts get-caller-identity --query '{Account:Account,Arn:Arn}' --output table
```

### Existing Atlas project and data

```dotenv
ATLAS_URI=mongodb+srv://USER:PASSWORD@CLUSTER.mongodb.net/?retryWrites=true&w=majority
TF_VAR_atlas_database=ask_source_quickstart
TF_VAR_atlas_collection=digital_asset_odv
TF_VAR_atlas_vector_index=ask_source_text_autoembed_quickstart
TF_VAR_atlas_search_index=ask_source_fulltext_quickstart
```

URL-encode any special characters in the Atlas database username/password. Keep the URI on one `.env` line and do not wrap it in shell commands or commit it.

By default, the bootstrap creates the dedicated quickstart collection and, only if it is empty, upserts synthetic records with `org_id`, `asset_id`, `asset_type`, `text`, `title`, `description`, and reserved `.example` source URLs. They are marked `quickstart_sample=true`; their citations are illustrative, not real publisher sources. If the collection already contains documents, it leaves them unchanged. After deployment approval, the MongoDB driver creates the named Vector Search and Search indexes and waits for both to be ready.

To use your own populated ODV without adding sample records, set `QUICKSTART_SEED_SAMPLE=false` and point `TF_VAR_atlas_database` and `TF_VAR_atlas_collection` to it. The preflight validates a record has `org_id`, `asset_id`, `asset_type`, `text`, `title`, and `source_url`. Existing compatible Search indexes are reused; an incompatible index with the same name is not modified and causes an explicit error.

Image search is currently text search over image descriptions/metadata filtered by `asset_type=image`; the visual Titan `image_embedding` query channel in the target diagram is not yet implemented.

The MongoDB user in `ATLAS_URI` needs `readWrite` for index creation and, when enabled, sample seeding. No Atlas Admin API key is required. Do not commit or print `.env`.

### Bedrock, Cognito, and UI

```dotenv
TF_VAR_search_planner_model_id=approved-planner-model-id
TF_VAR_agent_model_id=approved-agent-model-id
TF_VAR_bedrock_model_arns=["arn:aws:bedrock:REGION::foundation-model/YOUR_MODEL"]
TF_VAR_cognito_domain_prefix=choose-a-globally-unique-prefix
```

The script enables Cognito auth and sets the CloudFront UI origin after the distribution is created. Cognito users are administrator-created and receive an immutable `custom:org_id` claim. No static AWS keys or user JWTs belong in `.env`.

## One-click deployment

Install the prerequisites, authenticate to the approved AWS profile (for AWS SSO, `aws sso login --profile "$AWS_PROFILE"`), fill `.env`, then run:

```bash
npm run quickstart
```

The script:

1. Verifies tools, Atlas connectivity, and the AWS caller account.
2. Connects to Atlas and, with the default dedicated database setting, creates the quickstart collection and upserts synthetic sample records. Set `QUICKSTART_SEED_SAMPLE=false` to use and validate your own populated ODV without adding sample documents.
3. Shows the tagged AWS foundation Terraform plan and waits for `CREATE_FOUNDATION`.
4. Builds and pushes the pinned MongoDB AI Search MCP and Strands agent images for `linux/arm64` with immutable source-derived tags.
5. Shows the AWS/AgentCore/Cognito/CloudFront plan and waits for `DEPLOY_QUICKSTART`; then creates or verifies the two Atlas Search indexes through the MongoDB driver before applying the plan.
6. Updates the Cognito callback and API CORS origin to the created CloudFront URL, showing the plan before requiring `UPDATE_UI_ORIGIN`.
7. Builds and uploads the static UI and invalidates CloudFront.

The quickstart never applies a plan without the exact confirmation token. It does not update the Atlas network access list. If the NAT IP is not already covered by your Atlas rules, add it after deployment before using search. NAT Gateway hourly and data charges apply.

## Add a test user and run it

After the deployment, create a Cognito user and set its publisher organization claim. Choose an `org_id` present in your Atlas ODV:

```bash
POOL_ID="$(cd infra/aws && terraform output -raw cognito_user_pool_id)"
aws cognito-idp admin-create-user --user-pool-id "$POOL_ID" \
  --username reader@example.com \
  --user-attributes '[{"Name":"email","Value":"reader@example.com"},{"Name":"custom:org_id","Value":"your-org-id"}]'
```

Open the deployed UI URL and sign in with that user:

```bash
cd infra/aws && terraform output -raw quickstart_ui_url
```

The UI uses Cognito authorization-code + PKCE, sends the ID token to the BFF, and never supplies an authoritative tenant ID. The BFF takes `org_id` from the verified token claim and the agent binds it into the SearchaaS MCP filter.

For a direct API smoke test, obtain a Cognito ID token from the configured OIDC flow (do not save it to `.env`) and run:

```bash
BFF_URL="$(cd infra/aws && terraform output -raw bff_api_url)"
curl --fail-with-body -H "Authorization: Bearer $USER_ID_TOKEN" \
  "$BFF_URL/api/organizations"
curl --fail-with-body -H "Authorization: Bearer $USER_ID_TOKEN" \
  -H 'Content-Type: application/json' \
  -d '{"question":"a query that matches the selected publisher ODV"}' \
  "$BFF_URL/api/ask"
```

## Clean up

Keep the same Terraform state and `.env`, then review the destroy plan:

```bash
./infra/aws/destroy.sh
```

The AWS VPC/NAT, Cognito pool, runtimes, S3 UI bucket, and other Terraform-managed AWS resources are removed. S3 bucket contents prevent destruction by design; remove only this quickstart's UI objects if Terraform reports a non-empty bucket. Atlas indexes, network access rules, data, and the existing cluster remain; remove unwanted synthetic records and Search indexes separately.

For an older Terraform state, review the [Atlas state handoff](infra/aws/README.md#migrating-an-older-terraform-state) before destroying the AWS stack.

## Important state and service boundaries

- Terraform state is local, single-owner, and contains Cognito's generated M2M client secret. Protect `infra/aws/terraform.tfstate` exactly like a credential; never commit or share it. This setup is for a short-lived demo only. Use an approved encrypted/locked backend and externally managed credentials before team or production use.
- The MongoDB driver manages the two Search indexes on an **existing** cluster; Atlas network rules are managed separately. The quickstart does not create/resize/delete the cluster.
- Asset ingestion, enrichment, Kinesis/Step Functions, and Atlas Stream Processing are not deployed. This quickstart searches existing ODV records. The UI's **Add an asset** section is a labeled, browser-only simulation of that pipeline: it tracks the eight intake stages and the `intake_jobs` document, but never uploads the file or writes to Atlas.
- AWS Terraform is in [`infra/aws/`](infra/aws/); AgentCore images are in [`services/`](services/); architecture and data contracts are in [`docs/specifications.md`](docs/specifications.md).

## Code checks (no deployment)

These commands validate code and Terraform without applying cloud resources:

The Vite build includes targeted browser polyfills for the Node-style Buffer, process, and stream dependencies pulled in by LeafyGreen's Emotion wrapper. Verify the production build in a browser, not just the TypeScript check, when updating those packages.

```bash
npm ci
npm run build
npm run lint
npm run build:bff
npm run test:atlas
npm run test:bff
npm run test:ui
(cd services/agentcore-agent && python3 -m unittest -v test_scope test_grounding)
bash -n scripts/quickstart.sh infra/aws/*.sh
docker run --rm -v "$PWD/infra/aws:/workspace" -w /workspace \
  hashicorp/terraform:1.11.4 fmt -check -recursive
docker run --rm -v "$PWD/infra/aws:/workspace" -w /workspace \
  hashicorp/terraform:1.11.4 validate
```
