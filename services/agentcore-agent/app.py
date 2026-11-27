"""AgentCore Strands agent that retrieves through MongoDB AI Search MCP."""

from __future__ import annotations

import json
import os
from contextlib import asynccontextmanager
from typing import Any, AsyncIterator

import mcp.client.streamable_http as mcp_streamable_http
from bedrock_agentcore.runtime import BedrockAgentCoreApp
from mcp import ClientSession
from strands import Agent, tool
from strands.models.bedrock import BedrockModel

from grounding import grounded_answer
from scope import build_search_arguments

app = BedrockAgentCoreApp()
AWS_REGION = os.environ.get("AWS_REGION") or os.environ.get("AWS_DEFAULT_REGION") or "us-east-1"
BEDROCK_MODEL_ID = os.environ.get("BEDROCK_MODEL_ID", "")
SEARCH_MCP_URL = os.environ.get("SEARCH_MCP_URL", "")
MCP_CREDENTIAL_PROVIDER = os.environ.get("MCP_CREDENTIAL_PROVIDER", "")
MCP_OAUTH_SCOPES = [scope for scope in os.environ.get("MCP_OAUTH_SCOPES", "").split() if scope]
LOCAL_MCP_NO_AUTH = os.environ.get("LOCAL_MCP_NO_AUTH", "false").lower() == "true"

TOOL_SYSTEM_PROMPT = (
    "You are the Ask the Source editorial research agent. "
    "Always call the search_assets tool first to retrieve evidence from the publisher archive. "
    "Answer only from the retrieved publisher evidence. Do not invent facts. "
    "Cite source titles and URLs. If the retrieved evidence does not support an answer, decline to make an unsupported claim."
)
EVIDENCE_SYSTEM_PROMPT = (
    "Answer only from the supplied publisher evidence. Do not invent facts. "
    "Use source titles and URLs as citations. If the evidence does not support an answer, say so."
)


@asynccontextmanager
async def _open_mcp_streams(
    url: str,
    headers: dict[str, str],
    timeout_seconds: float = 120.0,
) -> AsyncIterator[tuple[Any, Any]]:
    """Open Streamable HTTP MCP transport across MCP Python SDK v1 and v2 signatures."""
    client_fn = getattr(mcp_streamable_http, "streamable_http_client", None)
    create_http_client = getattr(mcp_streamable_http, "create_mcp_http_client", None)
    if client_fn is not None and create_http_client is not None:
        async with create_http_client(headers=headers or None) as http_client:
            async with client_fn(url, http_client=http_client) as streams:
                yield streams[0], streams[1]
        return

    legacy_fn = getattr(mcp_streamable_http, "streamablehttp_client", None)
    if legacy_fn is None:
        raise RuntimeError("No compatible streamable HTTP client found in mcp.client.streamable_http.")
    async with legacy_fn(
        url,
        headers=headers,
        timeout=timeout_seconds,
        sse_read_timeout=timeout_seconds,
    ) as streams:
        yield streams[0], streams[1]


def _tool_payload(result: Any) -> dict[str, Any]:
    if getattr(result, "isError", False):
        raise RuntimeError(f"MongoDB AI Search MCP tool failed: {result.content}")
    structured = getattr(result, "structuredContent", None) or getattr(result, "structured_content", None)
    if isinstance(structured, dict):
        return structured
    for item in getattr(result, "content", []):
        if getattr(item, "type", None) == "text":
            try:
                parsed = json.loads(item.text)
            except (TypeError, json.JSONDecodeError):
                continue
            if isinstance(parsed, dict):
                return parsed
    raise RuntimeError("MongoDB AI Search MCP returned no structured search result.")


async def _call_search_mcp(
    query: str,
    top_k: int,
    trusted_org_id: str,
    trusted_asset_type: str | None,
    token: str | None,
) -> dict[str, Any]:
    if not SEARCH_MCP_URL:
        raise RuntimeError("SEARCH_MCP_URL is required for AgentCore search.")
    arguments = build_search_arguments(query, top_k, trusted_org_id, trusted_asset_type)
    headers = {"Authorization": f"Bearer {token}"} if token else {}
    async with _open_mcp_streams(SEARCH_MCP_URL, headers=headers, timeout_seconds=120.0) as (
        read_stream,
        write_stream,
    ):
        async with ClientSession(read_stream, write_stream) as session:
            await session.initialize()
            result = await session.call_tool("auto_search", arguments)
    payload = _tool_payload(result)
    hits = []
    for row in payload.get("results", []):
        metadata = row.get("metadata") or {}
        # Defense in depth: reject any record if Atlas/SearchaaS did not preserve the bound tenant.
        if metadata.get("org_id") != trusted_org_id:
            continue
        if trusted_asset_type and metadata.get("asset_type") != trusted_asset_type:
            continue
        source_url = str(metadata.get("source_url") or "")
        if not source_url.startswith(("https://", "http://")):
            continue
        hits.append({
            "asset_id": str(metadata.get("asset_id") or metadata.get("_id") or source_url),
            "title": str(metadata.get("title") or row.get("content") or "Publisher source"),
            "excerpt": str(row.get("content") or metadata.get("description") or ""),
            "text": str(row.get("content") or ""),
            "description": str(metadata.get("description") or row.get("content") or ""),
            "source_url": source_url,
            "asset_type": metadata.get("asset_type"),
            "published_at": metadata.get("published_at"),
            "org_id": trusted_org_id,
        })
    return {"strategy": payload.get("strategy"), "results": hits[:top_k]}


async def _retrieve(
    query: str,
    top_k: int,
    trusted_org_id: str,
    trusted_asset_type: str | None,
) -> dict[str, Any]:
    if LOCAL_MCP_NO_AUTH:
        return await _call_search_mcp(query, top_k, trusted_org_id, trusted_asset_type, None)
    if not MCP_CREDENTIAL_PROVIDER:
        raise RuntimeError("MCP_CREDENTIAL_PROVIDER is required outside local no-auth mode.")

    from bedrock_agentcore.identity.auth import requires_access_token

    @requires_access_token(
        provider_name=MCP_CREDENTIAL_PROVIDER,
        scopes=MCP_OAUTH_SCOPES,
        auth_flow="M2M",
    )
    async def retrieve_with_identity(*, access_token: str) -> dict[str, Any]:
        return await _call_search_mcp(query, top_k, trusted_org_id, trusted_asset_type, access_token)

    return await retrieve_with_identity()


def build_tenant_search_tool(
    trusted_org_id: str,
    default_asset_type: str | None,
    max_limit: int,
    collected_evidence: dict[str, Any],
):
    """Create a Strands @tool with trusted_org_id bound via closure (never exposed to the LLM)."""

    @tool
    async def search_assets(query: str, asset_type: str = "", limit: int = 5) -> str:
        """Search the authenticated publisher's archive in MongoDB AI Search MCP.

        Args:
            query: Search query describing the story, topic, or media asset.
            asset_type: Optional filter ('article', 'image', 'video', 'audio', 'pdf').
            limit: Maximum number of results to retrieve (1-20).
        """
        effective_type = default_asset_type or (asset_type.strip().lower() or None)
        bounded_limit = min(max(int(limit or max_limit), 1), 20)
        evidence = await _retrieve(query, bounded_limit, trusted_org_id, effective_type)
        collected_evidence["strategy"] = evidence.get("strategy")
        existing_ids = {item["asset_id"] for item in collected_evidence["results"]}
        for hit in evidence.get("results", []):
            if hit["asset_id"] not in existing_ids:
                collected_evidence["results"].append(hit)
                existing_ids.add(hit["asset_id"])
        return json.dumps(evidence, ensure_ascii=False)

    return search_assets


async def _stream_text(agent: Agent, prompt: str) -> str:
    parts: list[str] = []
    async for event in agent.stream_async(prompt):
        if event.get("data"):
            parts.append(str(event["data"]))
    return "".join(parts)


@app.entrypoint
async def invoke(payload: dict[str, Any]) -> dict[str, Any]:
    # BFF must invoke this runtime with an org_id from verified identity claims.
    # The browser/model never supplies the tenant filter directly.
    trusted_org_id = str(payload.get("trusted_org_id") or "").strip()
    question = str(payload.get("question") or "").strip()
    if not trusted_org_id:
        raise ValueError("The authenticated BFF must provide trusted_org_id.")
    if not question:
        raise ValueError("A question is required.")
    if not BEDROCK_MODEL_ID:
        raise RuntimeError("BEDROCK_MODEL_ID must name an approved Bedrock model.")

    asset_type = str(payload.get("trusted_asset_type") or "").strip() or None
    top_k = min(max(int(payload.get("top_k", 5)), 1), 20)
    model = BedrockModel(model_id=BEDROCK_MODEL_ID, region_name=AWS_REGION)

    async def ask_with_tool(collected: dict[str, Any]) -> str:
        agent = Agent(
            model=model,
            tools=[build_tenant_search_tool(trusted_org_id, asset_type, top_k, collected)],
            system_prompt=TOOL_SYSTEM_PROMPT,
        )
        return await _stream_text(agent, question)

    async def ask_with_evidence(evidence: list[dict[str, Any]]) -> str:
        agent = Agent(model=model, system_prompt=EVIDENCE_SYSTEM_PROMPT)
        prompt = f"Question: {question}\n\nPublisher evidence JSON:\n{json.dumps(evidence, ensure_ascii=False)}"
        return await _stream_text(agent, prompt)

    async def retrieve(query: str, limit: int) -> dict[str, Any]:
        return await _retrieve(query, limit, trusted_org_id, asset_type)

    return await grounded_answer(
        question=question,
        top_k=top_k,
        retrieve=retrieve,
        ask_with_tool=ask_with_tool,
        ask_with_evidence=ask_with_evidence,
    )


if __name__ == "__main__":
    app.run()
