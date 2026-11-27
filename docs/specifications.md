# Ask the Source — Architecture and Quickstart Specifications

## 1. Purpose and business value

Ask the Source makes decades of publisher reporting and media assets discoverable through natural-language questions and image-aware search. The experience is embedded in the publisher workflow: readers can ask questions alongside an article, researchers can assemble source-backed briefs, and editors can find images and other assets to reuse.

The business value is to turn an existing content archive into reusable, attributable context without moving its source of truth out of the publisher's systems. Answers and search results carry source URLs, and every retrieval is constrained to an authenticated publisher organization. This supports trust, reuse, and auditing while allowing the publisher to measure useful source opens, time to find the right asset, freshness, latency, reliability, and cost per successful outcome.

The deck's central product principles are:

- Meet the reader in context rather than sending them to a separate destination.
- Treat every answer as grounded in inspectable source material.
- Use content and retrieval as the durable value; models are replaceable services.
- Make tenant correctness, freshness, governance, and cost visible operating concerns.

## 2. Scope and quickstart acceptance

The supported quickstart deploys a real cloud read/search path against an **existing Atlas project and cluster**. It prepares the ODV collection and indexes, creates a private AWS egress path with a stable Atlas allowlist IP, deploys SearchaaS as an MCP AgentCore Runtime and a Strands agent runtime, and publishes the authenticated UI/API path.

The quickstart does not create an Atlas cluster or implement the architecture's asset intake/enrichment write path. The existing `digital_asset_odv` must be populated by the publisher's existing ingestion system or by the explicitly confirmed illustrative sample records.

## 3. Architecture

The architecture below follows the supplied `ask-the-source-intake-architecture.drawio.png` and `ask-the-source-agentic-rag-architecture.png`. The diagrams define the full target system. The deployed quickstart implements the read path and its prerequisites; the write/intake path remains a separate implementation boundary.

### 3.1 Asset intake, enrichment, and indexing

1. **Client upload and accept.** A client obtains a presigned PUT URL for Amazon S3, uploads an asset, and posts intake metadata to the Intake Lambda at `POST /intake`.
2. **Job acknowledgement and intake bus.** Intake Lambda persists a job in MongoDB Atlas `intake_jobs`, publishes a record to Amazon Kinesis `ats-intake-jobs`, and returns HTTP 202 with a `job_id`. The job dashboard can poll or display the accepted job.
3. **Per-type enrichment.** Kinesis events route by `asset_type` to AWS Step Functions workflows keyed by `job_id`:
   - Image: Amazon Bedrock description and Titan image embedding.
   - Video: Amazon Transcribe speech-to-text plus Bedrock/Titan frame embeddings.
   - Audio: Amazon Transcribe speech-to-text.
   - PDF: Amazon Textract extraction and optional Bedrock/Titan page embeddings.
4. **Enriched streams.** Each workflow writes its enriched records to a type-specific Kinesis stream: `ats-enriched-image`, `ats-enriched-video`, `ats-enriched-audio`, or `ats-enriched-pdf`.
5. **Atlas Stream Processing to ODV.** Kinesis enhanced fan-out delivers each stream to its matching Atlas Stream Processing processor (`asp-image-to-odv`, `asp-video-to-odv`, `asp-audio-to-odv`, `asp-pdf-to-odv`). Processors merge records into one MongoDB operational data view collection: `digital_asset_odv`.
6. **Indexes on the ODV only.** `digital_asset_odv` is indexed for text embeddings using autoEmbed with Voyage-4-Lite, image vectors using Titan image embeddings, and lexical full-text search using Atlas Search. The diagram specifies the ODV as the indexed collection.

### 3.2 Question, retrieval, and grounded answer

1. **Ask the Source UI.** The user submits a question or image over HTTPS. CloudFront serves the static UI from Amazon S3 and routes Ask/chat calls to API Gateway.
2. **BFF and tenant context.** API Gateway invokes a BFF Lambda. The BFF authenticates the request, resolves `org_id`, and injects that trusted tenant context into the agent request. The client must not be authoritative for `org_id`.
3. **Agent orchestration.** Amazon Bedrock AgentCore hosts the runtime and a Strands agent. The agent plans, invokes tools, and applies refusal behavior. MongoDB AI Search is exposed as an MCP server with retrieval tools.
4. **Query embedding paths.** Text queries use autoEmbed/query on the text channel. Image queries use Titan `embed-image-v1` on the image channel.
5. **Search the existing ODV.** Text retrieval combines vector search and Atlas Search full-text search. Image retrieval uses `$vectorSearch`. Both operate over `digital_asset_odv` and are filtered by `org_id`.
6. **Retrieval and ranking.** Text hits from autoEmbed and full-text search can be reranked by the Voyage AI reranker. Image hits can optionally be combined with text hits through reciprocal rank fusion (RRF); the dashed fusion paths in the diagram are optional. The resulting ranked or fused evidence is returned to the agent.
7. **Grounded answer and citations.** Evidence chunks include `source_url` and `org_id`. Bedrock generates an answer grounded in the evidence; the UI returns the answer with citations linking to the sources.

### 3.3 Request and data flow

```text
Asset client → S3 upload → Intake Lambda → intake_jobs + Kinesis
  → asset-type Step Functions → enrichment services → enriched Kinesis
  → Atlas Stream Processing → digital_asset_odv → text/vector/FTS indexes

User → CloudFront/S3 UI → API Gateway → BFF Lambda (trusted org_id)
  → AgentCore / Strands → MongoDB AI Search MCP
  → text vector + FTS, and/or image vector search on digital_asset_odv
  → rerank / optional RRF → evidence with source_url → Bedrock → cited UI answer
```

### 3.4 Tenant and source invariants

- Tenant identity is authenticated and bound by the BFF/service layer, not accepted as a trusted client filter.
- Every retrieval path (text, image, lexical, reranked, or fused) is restricted by the same `org_id`.
- Result limits are bounded, and returned evidence retains its `source_url` and organization identity.
- A generated answer must be based on retrieved evidence; when evidence is inadequate, the agent should decline to make an unsupported claim.
- The ODV is the unified indexed view; the ingestion process must upsert records by stable asset identity to support continuous updates.

### 3.5 Deployed quickstart boundary

`npm run quickstart` orchestrates two guarded Terraform phases. It uses the MongoDB Atlas provider to allowlist the AgentCore NAT EIP and create text AutoEmbed and full-text indexes on the existing ODV. It then deploys private AgentCore VPC networking, the SearchaaS MCP runtime, the Strands agent, Cognito, API Gateway/Lambda BFF, private S3, and CloudFront. The helper connects to Atlas to create the ODV collection if missing and offers optional sample data only when the collection is empty.

The local Compose/API/worker implementation has been removed. There are no local queue substitutes or deterministic local search fallbacks. The cloud agent binds the trusted BFF tenant context into the SearchaaS MCP call and checks that returned documents and citations remain within that tenant.

## 4. Technology stack

### Target architecture from the diagrams

| Area | Components |
| --- | --- |
| Static experience and routing | Amazon S3, Amazon CloudFront, HTTPS |
| API and tenant-aware backend | Amazon API Gateway, AWS Lambda (BFF and Intake) |
| Upload and event intake | Amazon S3 presigned PUT, MongoDB Atlas `intake_jobs`, Amazon Kinesis `ats-intake-jobs` |
| Workflow orchestration and enrichment | AWS Step Functions, Amazon Bedrock, Amazon Transcribe, Amazon Textract |
| Enriched event transport | Amazon Kinesis type-specific enriched streams, enhanced fan-out (EFO) |
| Stream transformation and content store | MongoDB Atlas Stream Processing, `digital_asset_odv` |
| Retrieval and agent tools | MongoDB AI Search MCP, Atlas Search, Atlas Vector Search, autoEmbed, Voyage AI reranker |
| Agent and generation | Amazon Bedrock AgentCore, Strands agent, Amazon Bedrock LLM |
| Embedding paths shown | Voyage-4-Lite for text autoEmbed; Titan image embedding for indexing/query paths |
| UI component system | LeafyGreen UI (`mongodb.design`) |

The deck's explanatory slides also mention MSK and Titan Embed V2 in a conceptual read path, while the supplied architecture diagrams specify Kinesis and show Titan image embedding (`embed-image-v1` on the query path). The implementation contract in this document follows the diagrams as requested; reconcile model/version and event-bus choices before production deployment.

### Deployed quickstart implementation

- React + TypeScript + Vite frontend using LeafyGreen UI and Cognito authorization-code + PKCE.
- API Gateway JWT authorizer and Lambda BFF; tenant scope is taken from validated JWT claims.
- Upstream MongoDB AI Search at pinned commit `ceaa1135cb20622ea1235a40cbf66bc94515692d`, deployed as the MCP AgentCore Runtime.
- Strands agent deployed as a separate AgentCore HTTP runtime and authenticated to SearchaaS with AgentCore Identity M2M OAuth.
- Existing Atlas cluster/ODV; the MongoDB driver creates the Vector Search AutoEmbed and Atlas Search indexes, while Atlas network access is managed separately.
- Terraform-managed VPC/NAT, Cognito, ECR, private S3, CloudFront, Lambda and API Gateway deployment path.

## 5. Data contracts (demo-level)

### Digital asset record (`digital_asset_odv`)

```json
{
  "asset_id": "stable publisher asset identifier",
  "org_id": "publisher organization identifier",
  "asset_type": "article | image | video | audio | pdf",
  "title": "Human-readable title",
  "description": "Enriched summary or extracted text",
  "text": "Searchable body, transcript, or extracted content",
  "source_url": "https://publisher.example/source",
  "published_at": "ISO-8601 timestamp",
  "image_embedding": "Target architecture vector field; generated by image model",
  "text_embedding": "Target architecture vector field; generated by autoEmbed"
}
```

The quickstart requires real ODV records with stable identity, tenant, type, content, and source fields. Vector embeddings are generated by Atlas AutoEmbed for text; image-vector query embedding and the full multimodal write path are not implemented here.

### Intake job (`intake_jobs`)

```json
{
  "job_id": "unique job identifier",
  "org_id": "trusted publisher organization identifier",
  "asset_id": "stable publisher asset identifier",
  "asset_type": "image | video | audio | pdf",
  "filename": "original file name",
  "status": "accepted | processing | complete | failed",
  "created_at": "ISO-8601 timestamp"
}
```

## 6. Deployed API surface

- `GET /api/organizations` — organization name/id derived from the verified JWT claim.
- `GET /api/assets?q=...&type=...` — authenticated, tenant-filtered asset search.
- `POST /api/ask` — authenticated source-grounded Q&A with citations.

The BFF ignores client-supplied tenant identifiers. The Strands tool does not expose `org_id` as a model-selectable argument; it binds the trusted value and verifies result tenant IDs. The UI displays citations and request traces. There is no API intake route in this quickstart. The UI's **Add an asset** section simulates the section 3.1 pipeline in the browser (upload, intake job, intake stream, per-type enrichment, enriched stream, stream processor, ODV merge, indexing) to show stage tracking and `intake_jobs` status transitions; it does not upload files or write data.

## 7. Prerequisites and operation

### Quickstart deployment

- Terraform 1.11+, AWS CLI, Docker Buildx, Node.js 20+, and npm.
- Approved AWS account and role-creation entitlement, an Atlas cluster and MongoDB URI with Search-index creation permissions, Bedrock model access, and a unique Cognito hosted-login prefix.
- Configure the ignored `.env` from `.env.example` and run `npm run quickstart`.

### Target architecture components not yet implemented

- AWS account and IAM roles for Step Functions, Bedrock/Transcribe/Textract enrichment, Kinesis stream consumers, and Atlas Stream Processing.
- Atlas cluster, ODV content, MongoDB database user and connection URI must already exist.
- Atlas network access must permit the setup workstation and AgentCore NAT egress; the MongoDB driver manages Search indexes without Atlas API credentials.
- Cognito is provided as a demo identity provider. Production publisher identity integration must replace or federate with it and provide the verified `org_id` claim.
- Bedrock model access plus Atlas AutoEmbed model availability.
- Production controls for tenant claims, upload validation, retention, observability, rate limits, retries, and dead-letter handling.

### Internal AWS resource policy applied to the Terraform starter

The Terraform starter targets the **Technical Services Team AWS account**, based on the user's confirmation. The Technical Services policy requires all taggable resources to carry:

- `owner`: lowercase `first.last` format.
- `keep_until`: `YYYY-MM-DD`; resources have a maximum 30-day lifespan and resources past this date are automatically terminated.

The Terraform AWS provider applies these values through `default_tags`; variable validation rejects an invalid owner or date outside the 30-day window, and a caller-account guard prevents planning against an unexpected AWS account. The quickstart displays each phase plan and requires explicit confirmation tokens; destroy requires `DESTROY`. The expected lifecycle is to use the lowest-cost setup that works and terminate the stack when the demo is done rather than relying on the automated reaper.

Technical Services access prerequisites are the approved MANA entitlement and completion of the TS Cloud Providers Usage Policy training. The standard PowerUserAccess entitlement does not include IAM permissions; a separate `10gen-aws-tsteam-member-iam` entitlement is needed before creating IAM roles/policies.

This target differs from the Corporate P&T cloud tag policy (`mongodb-owner` and `mongodb-env`). Do not reuse the TS Team Terraform root in a Corporate P&T account. If the deployment account changes, select its applicable policy and retag/revalidate before planning.

## 8. Security, reliability, and evaluation

- Never trust a browser-supplied tenant ID in production; derive it from authenticated identity and propagate it through BFF, agent, MCP tool, and database query.
- Validate upload type/size and bind each uploaded object and intake job to its organization.
- Keep source links and audit metadata with retrieved evidence; log request/job IDs without leaking sensitive content.
- Production ingestion should be idempotent, retryable, and observable across intake, per-type workflow, enriched stream, and ODV upsert boundaries.
- Evaluate with tenant-correctness and freshness checks, useful results/source grounding, response latency and reliability, and cost per successful outcome.
- The pilot should agree on baseline, success criteria, and measurement window before comparing with the existing retrieval/model stack.

## 9. Explicit non-goals for this quickstart

- Creating AWS accounts or claiming a zero-configuration production deployment; an approved account, Atlas project/API key and user, model access, and configuration are required.
- Full intake/enrichment deployment (S3 presigned upload, Intake Lambda, Step Functions, Bedrock/Transcribe/Textract workers, enriched Kinesis consumers, and Atlas Stream Processing/EFO), and creation of a new Atlas project/cluster.
- Recreating cloud services locally; local Docker/fixture deployment is intentionally not shipped.
- Production publisher identity integration and real image-vector query generation; the upstream SearchaaS repo searches indexed text/metadata and descriptions.
- A production-grade vector index or model-quality benchmark.

The one-command `npm run quickstart` is a guarded, multi-phase AWS + existing Atlas deployment, not a local simulator. It provisions the read/search path and Atlas indexes/access list. The diagrams' intake/enrichment workflows and Atlas Stream Processing still need implementation before the full target architecture is complete.

## 10. Internal policy references

- [Technical Services AWS | GCP | Azure Usage Policy](https://wiki.corp.mongodb.com/spaces/cs/pages/296295857/Technical+Services+AWS+GCP+Azure+Usage+Policy)
- [How to get access TS Team AWS](https://wiki.corp.mongodb.com/spaces/cs/pages/155327182/How+to+get+access+TS+Team+AWS)
- [Cloud Tag Policy](https://wiki.corp.mongodb.com/spaces/SEC/pages/560370899/Cloud+Tag+Policy) — applies to Corporate P&T AWS accounts, not the TS Team tag profile used by this Terraform starter.
