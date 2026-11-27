"""Grounding rules for agent answers: only return model text backed by retrieved evidence."""

from __future__ import annotations

from typing import Any, Awaitable, Callable

REFUSAL = "I could not find a citable source in this publisher’s archive."

Retrieve = Callable[[str, int], Awaitable[dict[str, Any]]]
AskWithTool = Callable[[dict[str, Any]], Awaitable[str]]
AskWithEvidence = Callable[[list[dict[str, Any]]], Awaitable[str]]


async def grounded_answer(
    *,
    question: str,
    top_k: int,
    retrieve: Retrieve,
    ask_with_tool: AskWithTool,
    ask_with_evidence: AskWithEvidence,
) -> dict[str, Any]:
    """Run the tool-using agent, and never return its text unless it is backed by evidence.

    - If the agent retrieved evidence through its tool, its answer is used.
    - If it answered without retrieving anything, that text is discarded. Evidence is
      retrieved directly and a new answer is generated from that evidence only.
    - If no evidence exists, the agent's text is discarded and the request is refused.
    """
    collected: dict[str, Any] = {"strategy": None, "results": []}
    answer = (await ask_with_tool(collected)).strip()

    if not collected["results"]:
        fallback = await retrieve(question, top_k)
        collected["strategy"] = fallback.get("strategy")
        collected["results"] = list(fallback.get("results", []))
        if collected["results"]:
            answer = (await ask_with_evidence(collected["results"][:top_k])).strip()

    results = collected["results"][:top_k]
    if not results:
        return {"answer": REFUSAL, "citations": [], "results": [], "strategy": collected["strategy"]}

    if not answer:
        answer = f"Found {len(results)} source{'s' if len(results) != 1 else ''} in this publisher’s archive."

    return {
        "answer": answer,
        "results": results,
        "citations": [
            {"asset_id": hit["asset_id"], "title": hit["title"], "source_url": hit["source_url"]}
            for hit in results
        ],
        "strategy": collected["strategy"],
    }
