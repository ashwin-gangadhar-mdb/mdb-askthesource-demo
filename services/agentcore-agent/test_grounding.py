import asyncio
import unittest

from grounding import REFUSAL, grounded_answer

HIT = {
    "asset_id": "arc-article-001",
    "title": "Flood defenses",
    "source_url": "https://coastline.example.org/flood",
    "org_id": "coastline-daily",
}


def run(**overrides):
    calls = {"retrieve": 0, "evidence": []}

    async def retrieve(_query, _limit):
        calls["retrieve"] += 1
        return overrides.get("fallback", {"strategy": "hybrid", "results": []})

    async def ask_with_tool(collected):
        collected["results"].extend(overrides.get("tool_hits", []))
        return overrides.get("tool_answer", "")

    async def ask_with_evidence(evidence):
        calls["evidence"].append(evidence)
        return "Answer generated from evidence."

    result = asyncio.run(grounded_answer(
        question="What happened to the coast?",
        top_k=5,
        retrieve=retrieve,
        ask_with_tool=ask_with_tool,
        ask_with_evidence=ask_with_evidence,
    ))
    return result, calls


class GroundingTests(unittest.TestCase):
    def test_uses_agent_answer_when_tool_returned_evidence(self):
        result, calls = run(tool_hits=[HIT], tool_answer="Grounded answer.")
        self.assertEqual(result["answer"], "Grounded answer.")
        self.assertEqual(result["citations"][0]["source_url"], HIT["source_url"])
        self.assertEqual(calls["retrieve"], 0)

    def test_discards_ungrounded_answer_and_regenerates_from_evidence(self):
        result, calls = run(tool_answer="Invented answer.", fallback={"strategy": "hybrid", "results": [HIT]})
        self.assertEqual(result["answer"], "Answer generated from evidence.")
        self.assertEqual(calls["evidence"], [[HIT]])
        self.assertNotIn("Invented", result["answer"])

    def test_refuses_and_discards_model_text_without_evidence(self):
        result, _ = run(tool_answer="Confident but unsupported answer.")
        self.assertEqual(result["answer"], REFUSAL)
        self.assertEqual(result["citations"], [])
        self.assertEqual(result["results"], [])


if __name__ == "__main__":
    unittest.main()
