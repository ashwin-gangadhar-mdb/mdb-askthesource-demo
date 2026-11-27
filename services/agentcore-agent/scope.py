"""Build SearchaaS arguments with tenant scope bound outside the model."""


def build_search_arguments(query: str, top_k: int, trusted_org_id: str, trusted_asset_type: str | None = None) -> dict:
    if not trusted_org_id:
        raise ValueError("A trusted org_id is required before retrieval.")
    if not query.strip():
        raise ValueError("A non-empty search query is required.")
    if not 1 <= top_k <= 20:
        raise ValueError("top_k must be between 1 and 20.")
    filters = {"org_id": trusted_org_id}
    if trusted_asset_type:
        if trusted_asset_type not in {"image", "video", "audio", "pdf", "article"}:
            raise ValueError("asset_type is not supported.")
        filters["asset_type"] = trusted_asset_type
    return {
        "query": query.strip(),
        "top_k": top_k,
        "filters": filters,
    }
