# AWS + Atlas Quickstart Infrastructure

Use the repository-level [`npm run quickstart`](../../README.md#one-click-deployment) for the supported one-click deployment. It loads the ignored root `.env`, checks the active TS Team account, validates Terraform, shows plans, requires explicit confirmation, prepares Atlas Search indexes, deploys immutable ARM64 images and AgentCore resources, then publishes the UI to private S3 behind CloudFront.

This Terraform root expects an **existing Atlas project and cluster**. The MongoDB driver creates or verifies the Search indexes using `ATLAS_URI`; no Atlas Administration API key is required. The URI is also supplied as an ephemeral Terraform value and written into Secrets Manager through a write-only secret-version attribute.

The AgentCore runtimes use a VPC with private subnets and NAT egress. Manage Atlas Network Access yourself; `agentcore_nat_egress_ip` provides the egress IP after deployment. Allow the workstation for index setup too. Prefer specific IPs to `0.0.0.0/0`, which permits connections from the entire IPv4 internet. NAT Gateway charges apply while the stack is provisioned.

## Architecture

### Read and search path

![Ask the Source read and search architecture](../../ask-the-source-agentic-rag-architecture.png)

The deployed quickstart serves the UI from private S3 through CloudFront. Ask and chat requests pass through API Gateway to the BFF Lambda, which authenticates the user and supplies trusted `org_id` context to the AgentCore-hosted Strands agent. The agent calls MongoDB AI Search through MCP; text retrieval uses vector and full-text search against the existing `digital_asset_odv`, and Bedrock returns a grounded answer with source citations.

The diagram also shows a Titan image-vector query path and optional reciprocal rank fusion. Those are target architecture paths, not part of this quickstart: image searches currently use text descriptions and metadata.

### Asset intake and indexing target

![Ask the Source asset intake and indexing architecture](../../ask-the-source-intake-architecture.drawio.png)

This target write path accepts uploads through presigned S3 URLs, records intake jobs, and routes events through Kinesis to per-asset Step Functions enrichment workflows. Enriched records flow through Atlas Stream Processing into the shared `digital_asset_odv`, where text, image-vector, and full-text indexes support retrieval.

This path is **not deployed by this Terraform quickstart**. The quickstart searches an ODV populated by an existing ingestion system or the optional illustrative sample records; it does not provision the intake Lambda, enrichment workflows, Kinesis consumers, or Atlas Stream Processing.

## Direct Terraform operation

For maintainers only; the quickstart script coordinates these stages and image tags:

1. `./deploy.sh` creates the tagged base ECR/S3 foundation.
2. `./build-agentcore-images.sh` builds and pushes immutable image tags derived from source.
3. Set `ATLAS_URI` for index setup, even when the runtime uses an existing Secrets Manager ARN. `./deploy-agentcore.sh` creates or verifies the indexes after approval, then applies VPC/NAT, Cognito, AgentCore MCP/agent, BFF, and CloudFront. Install project dependencies with `npm ci` first.
4. `./destroy.sh` plans and removes Terraform-managed resources after review and `DESTROY` confirmation.

The destroy script restores the AgentCore and Cognito feature flags from deployed resources in state. Quickstart enables these flags only in its process, so `.env` may still contain `false`. Restoring Cognito keeps destroy planning pointed at its generated OAuth client credentials rather than empty external OAuth inputs. For deployments using external OAuth, supply the same client credentials used during deployment.

The local Terraform state is single-owner and contains Cognito's generated M2M app-client secret. Protect it as a credential. Do not commit/share state, plans, `.env`, or API credentials. Production use requires an approved encrypted/locked state backend and externally managed secrets.

## Migrating an older Terraform state

The Atlas provider remains available only to hand off resources created by previous versions. A normal plan shows any previously managed Atlas indexes and access-list entry being removed from Terraform state **without deletion**; review and apply that plan before using `destroy.sh`. The destroy script refuses to run while those legacy resources remain in state, because a Terraform destroy plan would otherwise delete them. The Search indexes and Atlas network rules remain after AWS cleanup.

To roll back to the previous Terraform-managed approach after handoff, restore the previous configuration and import the existing Atlas resources into state; do not recreate or delete them blindly. Atlas API credentials are needed again for that older workflow.

## Not deployed by this quickstart

The repository does not implement the write/intake architecture: presigned asset upload, Intake Lambda, Step Functions enrichment, Kinesis producers/consumers, Transcribe/Textract jobs, or Atlas Stream Processing. It searches documents already present in the Atlas ODV. See [`docs/specifications.md`](../../docs/specifications.md) for the target design and implementation boundary.
